import AppKit
import SwiftUI

enum DesktopRightPanel:Equatable{case lyrics,queue}

enum DesktopSidecarSizing{
    static let defaultWidth:CGFloat=288
    static let gutter:CGFloat=12
    static func clamp(_ width:CGFloat,available:CGFloat)->CGFloat{
        let upper=max(0,min(560,available-360-gutter))
        let lower=min(250,upper)
        return min(upper,max(lower,width.isFinite ? width:defaultWidth))
    }
}

/// One locally persisted width for both rails. The browsing hierarchy remains
/// mounted when switching panels; only the lightweight divider and rail resize.
@MainActor
struct DesktopSidecarSplit<Content:View,Panel:View>:View{
    let panelVisible:Bool
    let content:Content
    let panel:Panel
    @AppStorage("noise.desktopSidecarWidth") private var savedWidth:Double=288
    @State private var dragOrigin:CGFloat?
    @State private var dragWidth:CGFloat?
    @State private var hovering=false

    init(panelVisible:Bool,@ViewBuilder content:()->Content,@ViewBuilder panel:()->Panel){
        self.panelVisible=panelVisible;self.content=content();self.panel=panel()
    }
    var body:some View{
        GeometryReader{geometry in
            let available=geometry.size.width
            let width=DesktopSidecarSizing.clamp(dragWidth ?? CGFloat(savedWidth),available:available)
            HStack(spacing:0){
                content.frame(width:max(0,available-(panelVisible ? width+DesktopSidecarSizing.gutter:0))).frame(maxHeight:.infinity).clipped()
                if panelVisible{
                    divider(width:width,available:available)
                    panel.frame(width:width).frame(maxHeight:.infinity)
                        .clipShape(RoundedRectangle(cornerRadius:14,style:.continuous))
                        .desktopGlassCard(radius:14,strength:0.055)
                        .transition(.identity)
                }
            }.animation(nil,value:panelVisible)
        }
        .onChange(of:panelVisible){_,visible in
            if !visible{dragOrigin=nil;dragWidth=nil;if hovering{hovering=false;NSCursor.arrow.set()}}
        }
        .onDisappear{if hovering{NSCursor.arrow.set()}}
    }
    private func divider(width:CGFloat,available:CGFloat)->some View{
        Capsule().fill(Color.white.opacity(hovering || dragOrigin != nil ? 0.45:0.16))
            .frame(width:2,height:36)
            .frame(width:DesktopSidecarSizing.gutter)
            .frame(maxHeight:.infinity)
            .contentShape(Rectangle())
            .onHover{inside in hovering=inside;if inside{NSCursor.resizeLeftRight.set()}else{NSCursor.arrow.set()}}
            .gesture(DragGesture(minimumDistance:0,coordinateSpace:.global)
                .onChanged{value in
                    if dragOrigin==nil{dragOrigin=width}
                    dragWidth=DesktopSidecarSizing.clamp((dragOrigin ?? width)-value.translation.width,available:available)
                }.onEnded{value in
                    savedWidth=Double(DesktopSidecarSizing.clamp((dragOrigin ?? width)-value.translation.width,available:available))
                    dragOrigin=nil;dragWidth=nil
                })
            .accessibilityElement()
            .accessibilityLabel("Ancho del panel lateral")
            .accessibilityValue("\(Int(width.rounded())) puntos")
            .accessibilityAdjustableAction{direction in
                switch direction{
                case .increment:savedWidth=Double(DesktopSidecarSizing.clamp(width+20,available:available))
                case .decrement:savedWidth=Double(DesktopSidecarSizing.clamp(width-20,available:available))
                @unknown default:break
                }
            }
    }
}
