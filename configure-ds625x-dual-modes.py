#!/usr/bin/env python3
"""Add isolated full-screen, unobstructed, and dashboard profiles for VOGE DS625X."""
from pathlib import Path
import sys
import shutil

root = Path(sys.argv[1]) if len(sys.argv) > 1 else Path("upstream")
profile_path = root / "App" / "MotorcycleProfile.swift"
controller_path = root / "App" / "ReceiverViewController.swift"
carplay_path = root / "App" / "CarPlayInfo.swift"
cfmoto_path = root / "App" / "CfmotoOutput.swift"
plist_path = root / "App" / "Info.plist"
project_path = root / "TDSCarKit.xcodeproj" / "project.pbxproj"
dashboard_source = Path(__file__).with_name("InstrumentDashboard.swift")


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
    '    case cfmoto700MT, cfmoto800MT, cfmoto675SRR, benelliTRK, vogeDS800X, vogeDS625XFullScreen, vogeDS625XUnobstructed = "vogeDS625X", vogeDS625XDashboard, zontes368E, zontes368G, zontes703RR, qjSRT550',
    "MotorcycleProfile cases")
profile = replace_once(profile,
    '.benelliTRK: "贝纳利 TRK 502/702/702X", .vogeDS800X: "无极 DS800X", .vogeDS625X: "无极 DS625X 7 寸", .zontes368E: "升仕 368E",',
    '.benelliTRK: "贝纳利 TRK 502/702/702X", .vogeDS800X: "无极 DS800X", .vogeDS625XFullScreen: "DS625X全屏（Beta）", .vogeDS625XUnobstructed: "DS625X无遮挡（Beta）", .vogeDS625XDashboard: "DS625X无遮挡+信息（Beta）", .zontes368E: "升仕 368E",',
    "DS625X display names")
profile = replace_once(profile,
    '    var menuTitle: String { self == .shouqu ? title : title + CWL("（实验）") }',
    '    var menuTitle: String {\n        if isVogeDS625X { return title }\n        return self == .shouqu ? title : title + CWL("（实验）")\n    }',
    "DS625X menu title suffix")
profile = replace_once(profile,
    "switch self { case .shouqu: return 960; case .vogeDS625X: return 1024; case .kove625X, .koveInstrument: return 640",
    "switch self { case .shouqu: return 960; case .vogeDS625XFullScreen, .vogeDS625XUnobstructed, .vogeDS625XDashboard: return 1024; case .kove625X, .koveInstrument: return 640",
    "DS625X width")
profile = replace_once(profile,
    "switch self { case .shouqu: return 416; case .vogeDS625X: return 608; case .kove625X, .koveInstrument: return 480",
    "switch self { case .shouqu: return 416; case .vogeDS625XFullScreen, .vogeDS625XUnobstructed, .vogeDS625XDashboard: return 608; case .kove625X, .koveInstrument: return 480",
    "DS625X height")
profile = replace_once(profile,
    "    var byteCatBLE: Bool { self == .kove450Rally }\n",
    "    var byteCatBLE: Bool { self == .kove450Rally }\n    var isVogeDS625X: Bool { self == .vogeDS625XFullScreen || self == .vogeDS625XUnobstructed || self == .vogeDS625XDashboard }\n    var isVogeDS625XUnobstructed: Bool { self == .vogeDS625XUnobstructed || self == .vogeDS625XDashboard }\n    var isVogeDS625XDashboard: Bool { self == .vogeDS625XDashboard }\n",
    "DS625X mode predicates")
profile = replace_exactly(profile, "if self == .vogeDS625X {", "if isVogeDS625X {", 3, "DS625X protocol profile conditions")

controller = controller_path.read_text(encoding="utf-8")
controller = replace_once(controller,
    "case browser, carLife, airPlay, tailing, ninebot, zeeho, ninebotSeven, ninebot43, zeehoSEPlus, zeehoAE2, cfmoto5, cfmoto62, cfmoto700MT, cfmoto800MT, cfmoto675SRR, benelliTRK, vogeDS800X, zontes368E, zontes368G, zontes703RR, qjSRT550, kove625X, moriniXCape1200, kove450Rally, kove800X, shouqu, zeehoAE4i, koveInstrument, vogeDS625X",
    "case browser, carLife, airPlay, tailing, ninebot, zeeho, ninebotSeven, ninebot43, zeehoSEPlus, zeehoAE2, cfmoto5, cfmoto62, cfmoto700MT, cfmoto800MT, cfmoto675SRR, benelliTRK, vogeDS800X, zontes368E, zontes368G, zontes703RR, qjSRT550, kove625X, moriniXCape1200, kove450Rally, kove800X, shouqu, zeehoAE4i, koveInstrument, vogeDS625XUnobstructed, vogeDS625XFullScreen, vogeDS625XDashboard",
    "HeadUnitOutput persisted cases")
controller = replace_once(controller,
    ".vogeDS800X, .vogeDS625X, .zontes368E",
    ".vogeDS800X, .vogeDS625XFullScreen, .vogeDS625XUnobstructed, .vogeDS625XDashboard, .zontes368E",
    "DS625X menu order")
controller = replace_once(controller,
    "            case .vogeDS625X: return .vogeDS625X\n",
    "            case .vogeDS625XUnobstructed: return .vogeDS625XUnobstructed\n            case .vogeDS625XFullScreen: return .vogeDS625XFullScreen\n            case .vogeDS625XDashboard: return .vogeDS625XDashboard\n",
    "DS625X output-to-profile mapping")
controller = replace_once(controller,
    '            (CWL("贝纳利"), [.benelliTRK]), (CWL("无极"), [.vogeDS800X, .vogeDS625X]),',
    '            (CWL("贝纳利"), [.benelliTRK]), (CWL("无极"), [.vogeDS800X, .vogeDS625XFullScreen, .vogeDS625XUnobstructed, .vogeDS625XDashboard]),',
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
profile = replace_once(profile,
    "            profile.voge = true\n            return profile",
    "            profile.voge = true\n            profile.showsDashboard = isVogeDS625XDashboard\n            return profile",
    "DS625X dashboard profile flag")

controller = replace_once(controller,
    "            guard let self, self.running, self.outputMode.motorcycleProfile != nil else { return }\n            self.updateMotorcycleStatus(message)\n        }",
    "            guard let self, self.running, self.outputMode.motorcycleProfile != nil else { return }\n            self.updateMotorcycleStatus(message)\n            if self.outputMode.motorcycleProfile?.isVogeDS625XDashboard == true {\n                InstrumentDashboardCenter.shared.setConnectionStatus(message)\n            }\n        }",
    "dashboard connection status")
controller = replace_once(controller,
    "    private func prepareExternalOutput(configuration: ReceiverConfiguration) {\n",
    "    private func prepareExternalOutput(configuration: ReceiverConfiguration) {\n        if configuration.motorcycleProfile?.isVogeDS625XDashboard == true {\n            InstrumentDashboardCenter.shared.start()\n            InstrumentDashboardCenter.shared.setConnectionStatus(\"正在连接仪表…\")\n        } else {\n            InstrumentDashboardCenter.shared.stop()\n        }\n",
    "dashboard service lifecycle start")
controller = replace_once(controller,
    "        running = false\n        sessionHasVehicleButton = false",
    "        InstrumentDashboardCenter.shared.stop()\n        running = false\n        sessionHasVehicleButton = false",
    "dashboard service lifecycle stop")

cfmoto = cfmoto_path.read_text(encoding="utf-8")
cfmoto = replace_once(cfmoto, "    var voge = false\n", "    var voge = false\n    var showsDashboard = false\n", "VOGE dashboard profile flag")
cfmoto = replace_once(cfmoto, "        private var scaledBufferSize = (0, 0)\n",
    "        private var scaledBufferSize = (0, 0)\n        private var dashboardOverlay: CGImage?\n        private var dashboardOverlayRevision = -1\n        private var dashboardOverlaySize = (0, 0)\n",
    "dashboard overlay cache")
cfmoto = replace_once(cfmoto,
    "            if CVPixelBufferGetWidth(image) == width, CVPixelBufferGetHeight(image) == height { return image }",
    "            if CVPixelBufferGetWidth(image) == width, CVPixelBufferGetHeight(image) == height, !profile.showsDashboard { return image }",
    "dashboard output buffer fast path")
cfmoto = replace_once(cfmoto,
    """            let bounds = CGRect(x: 0, y: 0, width: width, height: height)
            compositor.render(positioned.composited(over: CIImage(color: .black)).cropped(to: bounds),
                              to: buffer, bounds: bounds, colorSpace: CGColorSpaceCreateDeviceRGB())""",
    """            let bounds = CGRect(x: 0, y: 0, width: width, height: height)
            var output = positioned.composited(over: CIImage(color: .black)).cropped(to: bounds)
            if profile.showsDashboard {
                let snapshot = InstrumentDashboardCenter.shared.snapshot()
                if dashboardOverlayRevision != snapshot.revision || dashboardOverlaySize != (width, height) {
                    dashboardOverlay = InstrumentDashboardRenderer.makeOverlay(width: width, height: height, snapshot: snapshot)
                    dashboardOverlayRevision = snapshot.revision
                    dashboardOverlaySize = (width, height)
                }
                if let dashboardOverlay {
                    output = CIImage(cgImage: dashboardOverlay).composited(over: output).cropped(to: bounds)
                }
            }
            compositor.render(output, to: buffer, bounds: bounds, colorSpace: CGColorSpaceCreateDeviceRGB())""",
    "dashboard overlay composition")
cfmoto = replace_once(cfmoto,
    "            scaledBufferSize = (0, 0)\n            latest = nil",
    "            scaledBufferSize = (0, 0)\n            dashboardOverlay = nil\n            dashboardOverlayRevision = -1\n            dashboardOverlaySize = (0, 0)\n            latest = nil",
    "dashboard overlay cleanup")
cfmoto_path.write_text(cfmoto, encoding="utf-8")

plist = plist_path.read_text(encoding="utf-8")
plist = replace_once(plist,
    "CarWithin 仅使用定位权限读取当前 Wi-Fi 名称，不会收集位置坐标。",
    "CarWithin 使用定位权限读取当前 Wi-Fi 名称；仅在启用 DS625X 信息模式时使用定位计算骑行数据和 GPS 海拔，向 Open-Meteo 发送约一公里精度的坐标查询天气及紫外线；不保存轨迹。",
    "dashboard weather location disclosure")
plist = replace_once(plist, "<string>bluetooth-central</string>", "<string>bluetooth-central</string>\n\t\t<string>location</string>", "dashboard background location")
plist_path.write_text(plist, encoding="utf-8")

if not dashboard_source.is_file():
    raise SystemExit(f"Missing dashboard source file: {dashboard_source}")
shutil.copyfile(dashboard_source, root / "App" / "InstrumentDashboard.swift")

project = project_path.read_text(encoding="utf-8")
project = replace_once(project,
    'A1B2C3D4E5F60718293A4B5E = { isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = "App/InstrumentVideoSession.swift"; sourceTree = "<group>"; };',
    'A1B2C3D4E5F60718293A4B5E = { isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = "App/InstrumentVideoSession.swift"; sourceTree = "<group>"; };\nD625DA5B0000000000000001 = { isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = "App/InstrumentDashboard.swift"; sourceTree = "<group>"; };\nD625DA5B0000000000000002 = { isa = PBXBuildFile; fileRef = D625DA5B0000000000000001; };',
    "dashboard project file references")
project = replace_once(project,
    "A1B2C3D4E5F60718293A4B5C,A1B2C3D4E5F60718293A4B5E,354FC70B8CB0A837B12B807B",
    "A1B2C3D4E5F60718293A4B5C,A1B2C3D4E5F60718293A4B5E,D625DA5B0000000000000001,354FC70B8CB0A837B12B807B",
    "dashboard project group")
project = replace_once(project,
    "A1B2C3D4E5F60718293A4B5D,A1B2C3D4E5F60718293A4B5F,43112985E0A8F7FAAB956A9E",
    "A1B2C3D4E5F60718293A4B5D,A1B2C3D4E5F60718293A4B5F,D625DA5B0000000000000002,43112985E0A8F7FAAB956A9E",
    "dashboard source build phase")
project_path.write_text(project, encoding="utf-8")
profile_path.write_text(profile, encoding="utf-8")
controller = replace_once(controller,
    '            InstrumentDashboardCenter.shared.start()\n',
    '            InstrumentDashboardCenter.shared.start()\n            videoSurface.setDashboardPreview(true)\n',
    "enable dashboard local preview")
controller = replace_once(controller,
    '            InstrumentDashboardCenter.shared.stop()\n',
    '            InstrumentDashboardCenter.shared.stop()\n            videoSurface.setDashboardPreview(false)\n',
    "disable dashboard local preview")
controller = replace_once(controller,
    '        InstrumentDashboardCenter.shared.stop()\n        running = false',
    '        InstrumentDashboardCenter.shared.stop()\n        videoSurface.setDashboardPreview(false)\n        running = false',
    "stop dashboard preview")
controller = replace_once(controller,
    "    private let videoActions = UIStackView()",
    """    private let videoActions = UIStackView()
    private let dashboardActions = UIStackView()
    private let dashboardPresetButton = UIButton(type: .system)
    private let dashboardSettingsButton = UIButton(type: .system)

    private func setDashboardActions(_ enabled: Bool) {
        dashboardActions.isHidden = !enabled
        updateDashboardPresetTitle()
    }

    private func updateDashboardPresetTitle() {
        dashboardPresetButton.setTitle("信息页：" + InstrumentDashboardCenter.shared.snapshot().preset.title, for: .normal)
    }

    @objc private func cycleDashboardPreset() {
        InstrumentDashboardCenter.shared.cyclePreset()
        updateDashboardPresetTitle()
    }

    @objc private func showDashboardSettings() {
        let settings = DashboardSettingsViewController(style: .insetGrouped)
        settings.onChange = { [weak self] in self?.updateDashboardPresetTitle() }
        let navigation = UINavigationController(rootViewController: settings)
        navigation.modalPresentationStyle = .formSheet
        present(navigation, animated: true)
    }
""", "dashboard buttons and live settings")
controller = replace_once(controller,
    "        stack.addArrangedSubview(videoActions)",
    """        stack.addArrangedSubview(videoActions)
        dashboardActions.axis = .horizontal
        dashboardActions.distribution = .fillEqually
        dashboardActions.spacing = 10
        dashboardPresetButton.configuration = .bordered()
        dashboardPresetButton.addTarget(self, action: #selector(cycleDashboardPreset), for: .touchUpInside)
        dashboardSettingsButton.configuration = .bordered()
        dashboardSettingsButton.setTitle("信息栏设置", for: .normal)
        dashboardSettingsButton.addTarget(self, action: #selector(showDashboardSettings), for: .touchUpInside)
        dashboardActions.addArrangedSubview(dashboardPresetButton)
        dashboardActions.addArrangedSubview(dashboardSettingsButton)
        dashboardActions.isHidden = true
        stack.addArrangedSubview(dashboardActions)
""", "dashboard control row")
controller = replace_once(controller,
    "            videoSurface.setDashboardPreview(true)",
    "            videoSurface.setDashboardPreview(true)\n            setDashboardActions(true)",
    "show dashboard actions")
controller = replace_once(controller,
    "            videoSurface.setDashboardPreview(false)",
    "            videoSurface.setDashboardPreview(false)\n            setDashboardActions(false)",
    "hide dashboard actions")
controller = replace_once(controller,
    "        videoSurface.setDashboardPreview(false)\n        running = false",
    "        videoSurface.setDashboardPreview(false)\n        setDashboardActions(false)\n        running = false",
    "stop dashboard actions")
controller_path.write_text(controller, encoding="utf-8")

surface_path = root / "App" / "H264Surface.swift"
surface = surface_path.read_text(encoding="utf-8")
surface = replace_once(surface, "    private var format: CMVideoFormatDescription?",
    """    private var dashboardPreviewLayer: CALayer?
    private var dashboardPreviewTimer: Timer?
    private var dashboardPreviewRevision = -1

    func setDashboardPreview(_ enabled: Bool) {
        dashboardPreviewTimer?.invalidate()
        dashboardPreviewTimer = nil
        dashboardPreviewLayer?.removeFromSuperlayer()
        dashboardPreviewLayer = nil
        dashboardPreviewRevision = -1
        guard enabled else { return }
        let overlay = CALayer()
        overlay.contentsGravity = .resize
        overlay.zPosition = 100
        layer.addSublayer(overlay)
        dashboardPreviewLayer = overlay
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            self.refreshDashboardPreview()
        }
        RunLoop.main.add(timer, forMode: .common)
        dashboardPreviewTimer = timer
        refreshDashboardPreview()
    }

    private func refreshDashboardPreview() {
        guard let overlay = dashboardPreviewLayer else { return }
        let dimensions = format.map { CMVideoFormatDescriptionGetDimensions($0) }
        let size = CGSize(width: Int(dimensions?.width ?? 1024), height: Int(dimensions?.height ?? 608))
        let rect = AVMakeRect(aspectRatio: size, insideRect: bounds)
        let snapshot = InstrumentDashboardCenter.shared.previewSnapshot()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        overlay.frame = rect
        if dashboardPreviewRevision != snapshot.revision {
            overlay.contents = InstrumentDashboardRenderer.makeOverlay(width: 1024, height: 608, snapshot: snapshot)
            dashboardPreviewRevision = snapshot.revision
        }
        CATransaction.commit()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        refreshDashboardPreview()
    }

    private var format: CMVideoFormatDescription?""", "shared dashboard local preview")
surface_path.write_text(surface, encoding="utf-8")
print("Applied: DS625X three modes, red-zone dashboard, weather cache, and shared VOGE connection settings.")
