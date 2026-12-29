import AVFoundation
import Foundation
import NoiseCore

/// Single output clock and bounded look-ahead. AVAudioPlayerNode receives
/// contiguous blocks; a transition buffer precedes the incoming file's exact
/// continuation, with no decoder restart at the user-visible handoff.
@MainActor
final class LocalPCMTransport {
    private struct Source {
        let index:Int
        let segment:UUID
        let url:URL
        let reader:PCMFileReader
        var position:Double
        var duration:Double{reader.duration}
    }
    private struct Candidate {
        let source:Source
        let prepared:PCMTransitionRenderer.Prepared?
        let frames:TransitionFrames?
    }
    let rate:Double=48000
    private let mixer = VocalMixer()
    var vocals: ((URL)->(URL,Double)?)?
    private var bufferLimit:Int64 { Int64(rate * (source.flatMap { vocals?($0.url) } == nil ? 2.0 : 0.40)) }
    private var engine:AVAudioEngine?
    private var node:AVAudioPlayerNode?
    private var eq:AVAudioUnitEQ?
    private var normalizerUnit:AVAudioUnitEQ?
    private var meter:PCMAudioMeter?
    private var meterTapInstalled=false
    private var normalizer=AudioNormalizer()
    private var normalizationEnabled=false
    private var visualEnabled=false
    func setVisualMeter(_ value:Bool) {
        guard value != visualEnabled else { return }
        visualEnabled=value
        updateMeter()
    }
    var visualAmplitude:Double { meter?.latestAmplitude() ?? 0 }
    private var normalizerSegment:UUID?
    private var meterClock:Double=0
    private var lastMeasurement:Double=0
    private var source:Source?
    private var candidate:Candidate?
    private struct NextRequest:Equatable {let segment:UUID;let url:URL;let index:Int;let plan:MixPlan?}
    private var nextRequest:NextRequest?
    private var pendingMark:Double?
    private var pendingUntil=Date.distantPast
    private var queue:[PCMClockSpan]=[]
    private var scheduled:Int64=0
    private var completed:Int64=0
    private var rendered:Int64=0
    private var audibleSegment:UUID?
    private var epoch=UUID()
    private var lookaheadEpoch=UUID()
    private var pumpTask:Task<Void,Never>?
    private var prepareTask:Task<Void,Never>?
    private var timer:Timer?
    private var backgroundClock=false
    private var routeObserver:NSObjectProtocol?
    private var ended=false
    private var finishing=false
    private var ready=false
    private var wantsPlay=false
    private var failed=false
    private var eqState=EqualizerState()
    private var level:Float=0.9
    var active:Bool{source != nil || engine != nil}
    var isPrepared:Bool{ready && active && !failed}
    var playing:Bool{wantsPlay && ready && node?.isPlaying==true}
    // Local files already held or being opened by the transport must not be evicted.
    var cacheProtectedURLs:Set<URL>{Set([source?.url,candidate?.source.url,nextRequest?.url].compactMap{$0})}
    var hasCommittedNext:Bool {
        guard let source,let audibleSegment else{return false}
        return source.segment != audibleSegment
    }
    var onPosition:((PCMClockSpan.Position,Bool,Bool)->Void)?
    var onEnd:(()->Void)?
    var onError:((Error)->Void)?
    func start(url:URL,index:Int,offset:Double,play:Bool,nextURL:URL?=nil,nextIndex:Int?=nil,nextPlan:MixPlan?=nil,mixBoundary:Bool=false) async throws {
        stop()
        let generation=epoch
        let reader=try await Task.detached(priority:.userInitiated){try PCMFileReader(url:url)}.value
        try Task.checkCancellation()
        guard generation==epoch else{throw CancellationError()}
        let format=AVAudioFormat(commonFormat:.pcmFormatFloat32,sampleRate:rate,channels:2,interleaved:false)!
        let graph=AVAudioEngine(),p=AVAudioPlayerNode()
        #if os(iOS)
        let filter=AVAudioUnitEQ(numberOfBands:10)
        #endif
        let normalizer=AVAudioUnitEQ(numberOfBands:1),meter=PCMAudioMeter()
        normalizer.bands[0].bypass=true;normalizer.globalGain=0
        graph.attach(p);graph.attach(normalizer)
        graph.connect(p,to:normalizer,format:format)
        #if os(iOS)
        graph.attach(filter);graph.connect(normalizer,to:filter,format:format);graph.connect(filter,to:graph.mainMixerNode,format:format)
        #else
        // Mac: bypass the entire 10-band node, not just its sliders.
        graph.connect(normalizer,to:graph.mainMixerNode,format:format)
        #endif
        self.meter=meter;normalizerUnit=normalizer
        graph.mainMixerNode.outputVolume=level
        engine=graph;node=p
        #if os(macOS)
        normalizer.bypass = !normalizationEnabled
        #endif
        updateMeter()
        #if os(iOS)
        eq=filter;applyEQ(eqState)
        #endif
        do{try graph.start()}catch{stop();throw error}
        // A UI boundary seek uses the decoder's exact duration, not a
        // rounded catalog duration. This prevents missing the transition
        // by a few frames when metadata and the decoded file differ.
        var start=offset
        if mixBoundary,let nextURL,let plan=nextPlan {
            let nextDuration=await Task.detached(priority:.userInitiated){(try? PCMFileReader(url:nextURL).duration) ?? .infinity}.value
            try Task.checkCancellation();guard generation==epoch else{throw CancellationError()}
            start=plan.window(outDuration:reader.duration,inDuration:nextDuration).outStart
        }
        source=Source(index:index,segment:UUID(),url:url,reader:reader,position:max(0,min(reader.duration,start)))
        audibleSegment=source?.segment;wantsPlay=play
        startClock()
        routeObserver=NotificationCenter.default.addObserver(forName:.AVAudioEngineConfigurationChange,object:graph,queue:.main){[weak self] _ in
            Task{@MainActor in
                guard let self,self.epoch==generation,self.active else{return}
                // A graph configuration reset invalidates old scheduled frames.
                self.fail(NoiseError.invalidFile)
            }
        }
        setNext(url:nextURL,index:nextIndex,plan:nextPlan,boundaryStart:mixBoundary ? start:nil)
        pump()
    }
    /// The Mac has no visual meter consumer. Avoid installing a realtime
    /// audio tap at all unless normalization (or an explicit meter) needs it.
    private func updateMeter(){
        let enabled=normalizationEnabled || visualEnabled
        meter?.setEnabled(enabled)
        guard let node,let meter else{return}
        #if os(macOS)
        let needsTap=enabled
        #else
        let needsTap=true
        #endif
        guard needsTap != meterTapInstalled else{return}
        if needsTap{
            node.installTap(onBus:0,bufferSize:2048,format:node.outputFormat(forBus:0)){buffer,_ in meter.capture(buffer)}
        }else{node.removeTap(onBus:0)}
        meterTapInstalled=needsTap
    }
    func setNormalization(_ enabled:Bool){
        guard normalizationEnabled != enabled else{return}
        normalizationEnabled=enabled;updateMeter()
        #if os(macOS)
        normalizerUnit?.bypass = !enabled
        #endif
        normalizer.reset();normalizerSegment=nil;meterClock=0;lastMeasurement=0
        normalizerUnit?.globalGain=0
    }
    private func normalize(segment:UUID,transition:Bool){
        guard normalizationEnabled else{return}
        guard playing,!transition else{
            _=meter?.read();meterClock=0;return
        }
        let now=ProcessInfo.processInfo.systemUptime
        if normalizerSegment != segment{
            normalizerSegment=segment;normalizer.resetEnergy();meterClock=now;lastMeasurement=0
            _=meter?.read();return
        }
        let elapsed=meterClock>0 ? min(0.25,max(0,now-meterClock)):0
        meterClock=now
        // Match the web timeupdate cadence, with interpolated gain every tick.
        if now-lastMeasurement>=0.25,let value=meter?.read(){
            lastMeasurement=now;normalizer.measure(rms:value.rms,peak:value.peak)
        }
        normalizer.advance(seconds:elapsed);normalizerUnit?.globalGain=normalizer.decibels
    }
    func setVolume(_ volume:Double){level=Float(MixPlan.clamp(volume,0,1));engine?.mainMixerNode.outputVolume=level}
    func applyEQ(_ state:EqualizerState) {
        eqState=state.normalized();guard let eq else{return}
        eq.globalGain=Float(eqState.enabled ? eqState.master:0)
        for (parameter,band) in zip(eq.bands,eqState.bands){
            switch band.type {case .lowshelf:parameter.filterType = .lowShelf;case .highshelf:parameter.filterType = .highShelf;case .peaking:parameter.filterType = .parametric}
            parameter.frequency=Float(min(band.frequency,rate*0.499))
            parameter.gain=Float(band.gain)
            parameter.bandwidth=Float(MixPlan.clamp(2*asinh(1/(2*band.q))/log(2),0.05,5))
            parameter.bypass = !eqState.enabled || !band.enabled
        }
        eq.bypass = !eqState.enabled
    }
    func setBackgroundMode(_ enabled:Bool){
        #if os(macOS)
        guard backgroundClock != enabled else{return}
        backgroundClock=enabled
        timer?.invalidate();timer=nil
        if active && (wantsPlay || !ready){startClock()}
        else if active{suspendIdleClock()}
        #endif
    }
    private func startClock(){
        guard timer==nil,active else{return}
        #if os(macOS)
        // Refill is also driven by played-back buffer completions. A slower
        // clock in the background does not change scheduled sample boundaries.
        let t=Timer(timeInterval:backgroundClock ? 0.20:0.08,repeats:true){[weak self] _ in
            MainActor.assumeIsolated{if let self{self.tick()}}
        }
        t.tolerance=backgroundClock ? 0.025:0.008
        #else
        let t=Timer(timeInterval:0.08,repeats:true){[weak self] _ in Task{@MainActor in self?.tick()}}
        #endif
        RunLoop.main.add(t,forMode:.common);timer=t
    }
    private func suspendIdleClock(){
        #if os(macOS)
        if ready && !wantsPlay{
            timer?.invalidate();timer=nil
            if backgroundClock{engine?.pause()}
        }
        #endif
    }
    private func playNode(){
        #if os(macOS)
        if let engine,!engine.isRunning{
            do{try engine.start()}catch{fail(error);return}
        }
        #endif
        node?.play()
    }
    func setPlaying(_ play:Bool){
        wantsPlay=play
        if play{startClock()}
        if play && ready{playNode()}else{node?.pause()}
        tick();suspendIdleClock()
    }
    func stop(){
        epoch=UUID();lookaheadEpoch=UUID()
        timer?.invalidate();timer=nil;prepareTask?.cancel();prepareTask=nil;pumpTask?.cancel();pumpTask=nil
        if let routeObserver{NotificationCenter.default.removeObserver(routeObserver)};routeObserver=nil
        node?.stop();engine?.stop()
        if meterTapInstalled{node?.removeTap(onBus:0);meterTapInstalled=false}
        engine=nil;node=nil;eq=nil
        normalizerUnit=nil;meter=nil;normalizer.reset();normalizerSegment=nil;meterClock=0;lastMeasurement=0
        source=nil;candidate=nil;nextRequest=nil;pendingMark=nil;queue=[];scheduled=0;completed=0;rendered=0;audibleSegment=nil
        wantsPlay=false;ready=false;ended=false;finishing=false;failed=false
    }
    /// Resolve and prepare separately from the active decoder. If an upstream
    /// file is not ready before the scheduled mark, play the current source
    /// normally, rather than jumping back or emitting an unfinished mix.
    func setNext(url:URL?,index:Int?,plan:MixPlan?,boundaryStart:Double?=nil){
        guard let outgoing=source,!hasCommittedNext,!finishing else{return}
        let request:NextRequest?
        if let url,let index,url.isFileURL {request=NextRequest(segment:outgoing.segment,url:url,index:index,plan:plan)}
        else{request=nil}
        guard request != nextRequest else{return}
        nextRequest=request
        prepareTask?.cancel();prepareTask=nil;candidate=nil;pendingMark=nil
        let revision=UUID();lookaheadEpoch=revision
        guard let request else{return}
        let url=request.url,index=request.index,plan=request.plan
        if let plan {
            let mark=boundaryStart ?? plan.window(outDuration:outgoing.duration,inDuration:.infinity).outStart
            if mark>=outgoing.position-1/rate{pendingMark=mark;pendingUntil=Date().addingTimeInterval(boundaryStart == nil ? 2:4)}
        }
        let generation=epoch,rate=rate
        prepareTask=Task { [weak self] in
            defer{if let self,self.lookaheadEpoch==revision,self.epoch==generation{self.pendingMark=nil;self.prepareTask=nil;self.pump()}}
            do{
                let reader=try await Task.detached(priority:.utility){try PCMFileReader(url:url)}.value
                guard let self,self.epoch==generation,self.lookaheadEpoch==revision,!Task.isCancelled,self.source?.segment==outgoing.segment else{return}
                let incoming=Source(index:index,segment:UUID(),url:url,reader:reader,position:0)
                var prepared:PCMTransitionRenderer.Prepared?,mapping:TransitionFrames?
                if let plan {
                    let frames=try TransitionFrames(plan:plan,outDuration:outgoing.duration,inDuration:incoming.duration,sampleRate:rate)
                    if frames.window.outStart >= (self.source?.position ?? .infinity)-1/rate {
                        self.pendingMark=frames.window.outStart
                        let work=Task.detached(priority:.userInitiated){try PCMTransitionRenderer.prepare(outgoing:outgoing.url,incoming:url,plan:plan,sampleRate:rate)}
                        do{prepared=try await withTaskCancellationHandler(operation:{try await work.value},onCancel:{work.cancel()});mapping=frames}catch{if Task.isCancelled{return}}
                    }
                }
                guard self.epoch==generation,self.lookaheadEpoch==revision,!Task.isCancelled,self.source?.segment==outgoing.segment,!self.finishing else{return}
                // Reject mixes whose start has already entered scheduled PCM.
                if let mapping,self.source!.position>mapping.window.outStart+1/rate{
                    self.candidate=Candidate(source:incoming,prepared:nil,frames:nil)
                }else{
                    self.candidate=Candidate(source:incoming,prepared:prepared,frames:mapping)
                }
                self.pump()
            }catch{}
        }
    }
    private func tick(){
        guard active,!failed else{return}
        if let node,let time=node.lastRenderTime,let clock=node.playerTime(forNodeTime:time),clock.sampleTime>=0 {
            let frames=Int64((Double(clock.sampleTime)*rate/max(1,clock.sampleRate)).rounded(.down))
            rendered=max(rendered,min(scheduled,frames))
        }
        rendered=max(rendered,completed)
        while queue.count>1,queue[0].end<=rendered{queue.removeFirst()}
        if let span=queue.first {
            let position=span.position(at:rendered)
            audibleSegment=position.segment
            let transition:Bool
            if case .transition=span.mapping{transition=true}else{transition=false}
            normalize(segment:position.segment,transition:transition)
            onPosition?(position,playing,!ready)
        }else if let source {
            onPosition?(PCMClockSpan.Position(index:source.index,segment:source.segment,seconds:source.position,duration:source.duration),playing,!ready)
        }
        if finishing && completed>=scheduled && !ended {
            ended=true;onEnd?();return
        }
        pump()
    }
    private func pump(){
        guard active,!finishing,!failed,pumpTask==nil,scheduled-rendered<bufferLimit else{return}
        let generation=epoch
        pumpTask=Task { [weak self] in
            guard let self else{return}
            defer{if self.epoch==generation {self.pumpTask=nil}}
            do{
                while self.epoch==generation,!Task.isCancelled,!self.finishing,self.scheduled-self.rendered<self.bufferLimit,var current=self.source {
                    var next=self.candidate
                    if let frames=next?.frames,let prepared=next?.prepared {
                        let remaining=(frames.window.outStart-current.position)*self.rate
                        if remaining<=1 && remaining>=(-1) {
                            guard let next else{break}
                            self.schedule(PCMBlock(prepared.audio),mapping:.transition(outgoing:current.index,outgoingSegment:current.segment,incoming:next.source.index,incomingSegment:next.source.segment,frames:frames))
                            var incoming=next.source;incoming.position=prepared.incomingContinuation
                            self.source=incoming;self.candidate=nil;self.nextRequest=nil;self.pendingMark=nil
                            continue
                        }
                        if remaining<(-1) {
                            if let value=next {next=Candidate(source:value.source,prepared:nil,frames:nil);self.candidate=next}
                        }
                    }
                    if current.position>=current.duration-0.0000001 {
                        if let next {
                            self.source=next.source;self.candidate=nil;self.nextRequest=nil;self.pendingMark=nil;continue
                        }
                        // Do not stall waiting for a download; AVPlayer handles
                        // the next network item via the normal end callback.
                        self.finishing=true
                        if self.scheduled==0{self.ended=true;self.onEnd?()}
                        break
                    }
                    var frames=8192
                    if let target=next?.frames?.window.outStart,next?.prepared != nil,target>current.position {
                        frames=min(frames,max(1,Int(((target-current.position)*self.rate).rounded(.down))))
                    }
                    if next?.prepared == nil,let mark=self.pendingMark {
                        let remaining=(mark-current.position)*self.rate
                        if remaining<=1 {
                            // Allow a bounded initial preparation at a seeked
                            // boundary, but never starve an audible stream.
                            if (!self.ready && Date()<self.pendingUntil) || (self.scheduled-self.rendered>Int64(self.rate*0.35)) {break}
                            self.pendingMark=nil
                        }else{frames=min(frames,max(1,Int(remaining.rounded(.down))))}
                    }
                    let oldPosition=current.position
                    let decoded=try await current.reader.read(at:oldPosition,maxFrames:frames,outputRate:self.rate)
                    guard self.epoch==generation,!Task.isCancelled else{return}
                    guard let block=decoded else{current.position=current.duration;self.source=current;continue}
                    let mix = self.vocals?(current.url)
                    let renderedBlock = await self.mixer.block(block,backing:mix?.0,voice:mix?.1 ?? 1,at:oldPosition,rate:self.rate)
                    guard self.epoch == generation, !Task.isCancelled else { return }
                    self.schedule(renderedBlock,mapping:.straight(index:current.index,segment:current.segment,start:oldPosition,duration:current.duration))
                    current.position=min(current.duration,oldPosition+Double(block.frames)/self.rate);self.source=current
                }
                if self.epoch==generation,!self.ready,self.scheduled>0 {
                    self.ready=true;if self.wantsPlay{self.playNode()}else{
                        #if os(macOS)
                        self.tick();self.suspendIdleClock()
                        #endif
                    }
                }
            }catch {
                if self.epoch==generation,!Task.isCancelled{self.fail(error)}
            }
        }
    }
    private func schedule(_ block:PCMBlock,mapping:PCMClockSpan.Mapping){
        guard let node,block.frames>0 else{return}
        let span=PCMClockSpan(first:scheduled,count:block.frames,sampleRate:rate,mapping:mapping)
        queue.append(span);scheduled=span.end
        let generation=epoch,end=span.end
        node.scheduleBuffer(block.buffer,at:nil,options:[],completionCallbackType:.dataPlayedBack){[weak self] _ in
            Task{@MainActor in
                guard let self,self.epoch==generation else{return}
                self.completed=max(self.completed,end)
                self.tick()
            }
        }
    }
    private func fail(_ error:Error){
        guard !failed else{return};failed=true;node?.pause();onError?(error)
    }
}
