#!/usr/bin/env python3
"""Split the VOGE DS625X output into full-screen and unobstructed profiles."""
from pathlib import Path
import sys

root = Path(sys.argv[1]) if len(sys.argv) > 1 else Path("upstream")
profile_path = root / "App" / "MotorcycleProfile.swift"
controller_path = root / "App" / "ReceiverViewController.swift"
carplay_path = root / "App" / "CarPlayInfo.swift"


def replace_once(source: str, old: str, new: str, label: str) -> str:
    count = source.count(old)
    if count != 1:
        raise SystemExit(f"{label}: expected exactly one match, found {count}")
    return source.replace(old, new, 1)


def replace_exactly(source: str, old: str, new: str, expected: int, label: str) -> str:
    count = source.count(old)
    if count != expected:
        raise SystemExit(f"{label}: expected {expected} matches, found {count}")
    return source.replace(old, new)


profile = profile_path.read_text(encoding="utf-8")
profile = replace_once(profile,
    "    case cfmoto700MT, cfmoto800MT, cfmoto675SRR, benelliTRK, vogeDS800X, vogeDS625X, zontes368E, zontes368G, zontes703RR, qjSRT550",
    '    case cfmoto700MT, cfmoto800MT, cfmoto675SRR, benelliTRK, vogeDS800X, vogeDS625XFullScreen, vogeDS625XUnobstructed = "vogeDS625X", zontes368E, zontes368G, zontes703RR, qjSRT550',
    "MotorcycleProfile cases")
profile = replace_once(profile,
    '.benelliTRK: "贝纳利 TRK 502/702/702X", .vogeDS800X: "无极 DS800X", .vogeDS625X: "无极 DS625X 7 寸", .zontes368E: "升仕 368E",',
    '.benelliTRK: "贝纳利 TRK 502/702/702X", .vogeDS800X: "无极 DS800X", .vogeDS625XFullScreen: "DS625X全屏（Beta）", .vogeDS625XUnobstructed: "DS625X无遮挡（Beta）", .zontes368E: "升仕 368E",',
    "DS625X display names")
profile = replace_once(profile,
    '    var menuTitle: String { self == .shouqu ? title : title + CWL("（实验）") }',
    '    var menuTitle: String {\n        if isVogeDS625X { return title }\n        return self == .shouqu ? title : title + CWL("（实验）")\n    }',
    "DS625X menu title suffix")
profile = replace_once(profile,
    "switch self { case .shouqu: return 960; case .vogeDS625X: return 1024; case .kove625X, .koveInstrument: return 640",
    "switch self { case .shouqu: return 960; case .vogeDS625XFullScreen, .vogeDS625XUnobstructed: return 1024; case .kove625X, .koveInstrument: return 640",
    "DS625X width")
profile = replace_once(profile,
    "switch self { case .shouqu: return 416; case .vogeDS625X: return 608; case .kove625X, .koveInstrument: return 480",
    "switch self { case .shouqu: return 416; case .vogeDS625XFullScreen, .vogeDS625XUnobstructed: return 608; case .kove625X, .koveInstrument: return 480",
    "DS625X height")
profile = replace_once(profile,
    "    var byteCatBLE: Bool { self == .kove450Rally }\n",
    "    var byteCatBLE: Bool { self == .kove450Rally }\n    var isVogeDS625X: Bool { self == .vogeDS625XFullScreen || self == .vogeDS625XUnobstructed }\n    var isVogeDS625XUnobstructed: Bool { self == .vogeDS625XUnobstructed }\n",
    "DS625X mode predicates")
profile = replace_exactly(profile, "if self == .vogeDS625X {", "if isVogeDS625X {", 3, "DS625X protocol profile conditions")

controller = controller_path.read_text(encoding="utf-8")
controller = replace_once(controller,
    "case browser, carLife, airPlay, tailing, ninebot, zeeho, ninebotSeven, ninebot43, zeehoSEPlus, zeehoAE2, cfmoto5, cfmoto62, cfmoto700MT, cfmoto800MT, cfmoto675SRR, benelliTRK, vogeDS800X, zontes368E, zontes368G, zontes703RR, qjSRT550, kove625X, moriniXCape1200, kove450Rally, kove800X, shouqu, zeehoAE4i, koveInstrument, vogeDS625X",
    "case browser, carLife, airPlay, tailing, ninebot, zeeho, ninebotSeven, ninebot43, zeehoSEPlus, zeehoAE2, cfmoto5, cfmoto62, cfmoto700MT, cfmoto800MT, cfmoto675SRR, benelliTRK, vogeDS800X, zontes368E, zontes368G, zontes703RR, qjSRT550, kove625X, moriniXCape1200, kove450Rally, kove800X, shouqu, zeehoAE4i, koveInstrument, vogeDS625XUnobstructed, vogeDS625XFullScreen",
    "HeadUnitOutput persisted cases")
controller = replace_once(controller,
    ".vogeDS800X, .vogeDS625X, .zontes368E",
    ".vogeDS800X, .vogeDS625XFullScreen, .vogeDS625XUnobstructed, .zontes368E",
    "DS625X menu order")
controller = replace_once(controller,
    "            case .vogeDS625X: return .vogeDS625X\n",
    "            case .vogeDS625XUnobstructed: return .vogeDS625XUnobstructed\n            case .vogeDS625XFullScreen: return .vogeDS625XFullScreen\n",
    "DS625X output-to-profile mapping")
controller = replace_once(controller,
    '            (CWL("贝纳利"), [.benelliTRK]), (CWL("无极"), [.vogeDS800X, .vogeDS625X]),',
    '            (CWL("贝纳利"), [.benelliTRK]), (CWL("无极"), [.vogeDS800X, .vogeDS625XFullScreen, .vogeDS625XUnobstructed]),',
    "DS625X brand menu group")
controller = replace_once(controller,
    '    private var motorcycleBluetoothKey: String { "motorcycleBLE-" + (outputMode.motorcycleProfile?.rawValue ?? "") }\n    private var motorcycleAddressKey: String { "motorcycleIP-" + (outputMode.motorcycleProfile?.rawValue ?? "") }',
    '    private var motorcycleStorageProfileKey: String {\n        guard let profile = outputMode.motorcycleProfile else { return "" }\n        return profile.isVogeDS625X ? "vogeDS625X" : profile.rawValue\n    }\n    private var motorcycleBluetoothKey: String { "motorcycleBLE-" + motorcycleStorageProfileKey }\n    private var motorcycleAddressKey: String { "motorcycleIP-" + motorcycleStorageProfileKey }',
    "shared DS625X connection settings")
carplay = carplay_path.read_text(encoding="utf-8")
carplay = replace_once(
    carplay,
    "    static let defaultWidthPhysicalMM = 200\n",
    "    static let defaultWidthPhysicalMM = 200\n\n    private static let vogeDS625XPhysicalAspectWidth = 16.0\n    private static let vogeDS625XPhysicalAspectHeight = 9.0\n    private static let vogeDS625XSafeAreaHeightRatio = 2.0 / 3.0\n",
    "DS625X display constants",
)
old_display = '''        var view = area; var safe = area; safe["drawUIOutsideSafeArea"] = true; view["safeArea"] = safe
        let widthPhysical = config.widthPhysicalMM
        let heightPhysical = max(1, Int((Double(widthPhysical) * Double(config.height) / Double(config.width)).rounded()))'''
new_display = '''        let isVogeDS625X = config.motorcycleProfile?.isVogeDS625X == true
        let isVogeDS625XUnobstructed = config.motorcycleProfile?.isVogeDS625XUnobstructed == true
        var view = area
        var safe = area
        if isVogeDS625XUnobstructed {
            safe["heightPixels"] = max(1, Int((Double(config.height) * vogeDS625XSafeAreaHeightRatio).rounded(.down)))
        }
        safe["drawUIOutsideSafeArea"] = !isVogeDS625XUnobstructed
        view["safeArea"] = safe
        let widthPhysical = config.widthPhysicalMM
        let heightPhysical: Int
        if isVogeDS625X {
            heightPhysical = max(1, Int((Double(widthPhysical) * vogeDS625XPhysicalAspectHeight / vogeDS625XPhysicalAspectWidth).rounded()))
        } else {
            heightPhysical = max(1, Int((Double(widthPhysical) * Double(config.height) / Double(config.width)).rounded()))
        }'''
carplay = replace_once(carplay, old_display, new_display, "DS625X display area")
carplay_path.write_text(carplay, encoding="utf-8")

profile_path.write_text(profile, encoding="utf-8")
controller_path.write_text(controller, encoding="utf-8")
print("Applied: DS625X dual modes, shared connection settings, and a 2/3 safe area for the unobstructed mode.")
