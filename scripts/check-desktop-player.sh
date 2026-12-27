#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
# Regression guard for Criss's explicit-only expansion requirement. These
# structural checks complement (not replace) interactive macOS QA.
python3 - <<'PY'
from pathlib import Path
import re
sources=Path('Sources/NoiseMac')
hits=[]
for p in sources.glob('*.swift'):
    for line in p.read_text().splitlines():
        if 'openExpandedPlayer(' in line and not re.search(r'\bfunc\s+openExpandedPlayer\(',line):
            hits.append((p.name,line.strip()))
assert len(hits)==1 and hits[0][0]=='PlayerViews.swift' and 'expandAction:{model.openExpandedPlayer()}' in hits[0][1], hits
model=(sources/'AppModel.swift').read_text()
assert '@Published private(set) var expandedPlayer = false' in model
assert len(re.findall(r'\bexpandedPlayer\s*=\s*true\b',model))==1
transport=(sources/'PlayerViews.swift').read_text().split('struct PlayerTimeline')[0]
assert transport.index('label: "Siguiente"') < transport.index('noise.expandPlayer') < transport.index('label: "Repetir:')
main=(sources/'MainView.swift').read_text()
assert 'DesktopPlayerBar(' in main and 'if model.expandedPlayer' in main
assert '.sheet(isPresented: $model.expandedPlayer)' not in main
assert 'MiniPlayer(' not in main
player=(sources/'PlayerViews.swift').read_text()
assert 'ActivityCloudButton(model:model,color:colors.muted,anchorActive:!model.expandedPlayer)' in player
assert 'ActivityCloudButton(model:model,color:.white)' in player
assert '.overlayPreferenceValue(ActivityCloudAnchor.self)' in main
settings=(sources/'SettingsView.swift').read_text()
assert 'ActivityCloudButton(' in settings and '.overlayPreferenceValue(ActivityCloudAnchor.self)' in settings
activity=(sources/'ActivityCenter.swift').read_text()
assert 'telegram.owner && !telegram.callbacks.isEmpty' in activity
assert 'service.press(' not in activity and 'telegram.press(' not in activity
print('Activity cloud: global placements and state-driven attention guard.')
print('Desktop player: explicit-only expansion, fixed top transport and in-window immersive view.')
PY
