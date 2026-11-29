import Foundation
import CoreGraphics
import CoreLocation
import CoreText
import MediaPlayer
import UIKit

struct InstrumentDashboardSnapshot: Equatable {
    var revision = 0
    var time = "--:--"
    var weather = "天气暂不可用"
    var battery = "--"
    var isCharging = false
    var connection = "连接中"
    var musicTitle = "暂无歌曲信息"
    var musicArtist = "iOS 未提供播放元数据"
}

final class InstrumentDashboardCenter: NSObject, CLLocationManagerDelegate {
    static let shared = InstrumentDashboardCenter()
    private static let weatherTextKey = "ds625xDashboardWeatherText"
    private static let weatherUpdatedKey = "ds625xDashboardWeatherUpdatedAt"

    private let lock = NSLock()
    private var state = InstrumentDashboardSnapshot()
    private let locationManager = CLLocationManager()
    private var timer: Timer?
    private var batteryObservers: [NSObjectProtocol] = []
    private var weatherTask: URLSessionDataTask?
    private var active = false
    private var lastLocationRequestAt = Date.distantPast

    private override init() {
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyKilometer
        locationManager.distanceFilter = 10_000
    }

    func snapshot() -> InstrumentDashboardSnapshot {
        lock.lock()
        defer { lock.unlock() }
        return state
    }

    private func update(_ change: (inout InstrumentDashboardSnapshot) -> Void) {
        lock.lock()
        var next = state
        change(&next)
        if next != state {
            next.revision = state.revision &+ 1
            state = next
        }
        lock.unlock()
    }

    func start() {
        if Thread.isMainThread { startOnMain() }
        else { DispatchQueue.main.async { [weak self] in self?.startOnMain() } }
    }

    private func startOnMain() {
        guard !active else { return }
        active = true
        locationManager.delegate = self
        UIDevice.current.isBatteryMonitoringEnabled = true
        batteryObservers = [
            NotificationCenter.default.addObserver(forName: UIDevice.batteryLevelDidChangeNotification,
                object: nil, queue: .main) { [weak self] _ in self?.refreshBattery() },
            NotificationCenter.default.addObserver(forName: UIDevice.batteryStateDidChangeNotification,
                object: nil, queue: .main) { [weak self] _ in self?.refreshBattery() }
        ]
        loadWeatherCache()
        refreshClock()
        refreshBattery()
        refreshMusic()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            guard let self, self.active else { return }
            self.refreshClock()
            self.refreshBattery()
            self.refreshMusic()
            self.requestWeatherLocationIfNeeded()
        }
        requestWeatherLocationIfNeeded()
    }

    func stop() {
        if Thread.isMainThread { stopOnMain() }
        else { DispatchQueue.main.async { [weak self] in self?.stopOnMain() } }
    }

    private func stopOnMain() {
        guard active else { return }
        active = false
        timer?.invalidate()
        timer = nil
        batteryObservers.forEach { NotificationCenter.default.removeObserver($0) }
        batteryObservers.removeAll()
        locationManager.stopUpdatingLocation()
        locationManager.delegate = nil
        weatherTask?.cancel()
        weatherTask = nil
        UIDevice.current.isBatteryMonitoringEnabled = false
        update { $0.connection = "未连接" }
    }

    func setConnectionStatus(_ message: String) {
        let value: String
        if message.contains("正在投屏") { value = "投屏中" }
        else if message.contains("仪表已连接") || message.contains("等待 CarPlay") { value = "已连接" }
        else if message.contains("失败") || message.contains("断开") || message.contains("超时") { value = "连接异常" }
        else if message.contains("正在连接") || message.contains("等待") { value = "连接中" }
        else { value = String(message.prefix(8)) }

        let apply: () -> Void = { [weak self] in
            guard let self else { return }
            self.update { $0.connection = value }
        }
        if Thread.isMainThread { apply() } else { DispatchQueue.main.async(execute: apply) }
    }

    private func refreshClock() {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm"
        let value = formatter.string(from: Date())
        update { $0.time = value }
    }

    private func refreshBattery() {
        let device = UIDevice.current
        let level = device.batteryLevel
        let value = level < 0 ? "--" : "\(Int((level * 100).rounded()))%"
        let charging = device.batteryState == .charging || device.batteryState == .full
        update {
            $0.battery = value
            $0.isCharging = charging
        }
    }

    private func refreshMusic() {
        // iOS may not expose another app's metadata to this process; nil is handled explicitly.
        let info = MPNowPlayingInfoCenter.default().nowPlayingInfo
        let title = (info?[MPMediaItemPropertyTitle] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let artist = (info?[MPMediaItemPropertyArtist] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let album = (info?[MPMediaItemPropertyAlbumTitle] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = title?.isEmpty == false ? title! : "暂无歌曲信息"
        let resolvedArtist = artist?.isEmpty == false ? artist! : (album?.isEmpty == false ? album! : "iOS 未提供播放元数据")
        update {
            $0.musicTitle = resolvedTitle
            $0.musicArtist = resolvedArtist
        }
    }

    private func loadWeatherCache() {
        guard let cached = UserDefaults.standard.string(forKey: Self.weatherTextKey), !cached.isEmpty else { return }
        update { $0.weather = cached }
    }

    private var weatherCacheIsFresh: Bool {
        let updated = UserDefaults.standard.double(forKey: Self.weatherUpdatedKey)
        return updated > 0 && Date().timeIntervalSince1970 - updated < 30 * 60
    }

    private func requestWeatherLocationIfNeeded() {
        guard active, !weatherCacheIsFresh,
              Date().timeIntervalSince(lastLocationRequestAt) > 10 * 60 else { return }
        switch locationManager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            lastLocationRequestAt = Date()
            locationManager.requestLocation()
        case .notDetermined:
            locationManager.requestWhenInUseAuthorization()
        case .denied, .restricted:
            if UserDefaults.standard.string(forKey: Self.weatherTextKey) == nil {
                update { $0.weather = "天气需定位权限" }
            }
        @unknown default:
            update { $0.weather = "天气暂不可用" }
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard active else { return }
        requestWeatherLocationIfNeeded()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard active, let location = locations.last,
              abs(location.timestamp.timeIntervalSinceNow) < 120 else { return }
        fetchWeather(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard active else { return }
        loadWeatherCache()
        if UserDefaults.standard.string(forKey: Self.weatherTextKey) == nil {
            update { $0.weather = "天气暂不可用" }
        }
    }

    private func fetchWeather(latitude: Double, longitude: Double) {
        guard active, !weatherCacheIsFresh else { return }
        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")
        components?.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.3f", latitude)),
            URLQueryItem(name: "longitude", value: String(format: "%.3f", longitude)),
            URLQueryItem(name: "current", value: "temperature_2m,weather_code"),
            URLQueryItem(name: "timezone", value: "auto")
        ]
        guard let url = components?.url else { return }
        weatherTask?.cancel()
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        weatherTask = URLSession.shared.dataTask(with: request) { [weak self] data, _, error in
            guard let self else { return }
            DispatchQueue.main.async {
                guard self.active else { return }
                guard error == nil, let data,
                      let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let current = root["current"] as? [String: Any],
                      let temperature = current["temperature_2m"] as? NSNumber,
                      let code = current["weather_code"] as? NSNumber else {
                    self.loadWeatherCache()
                    if UserDefaults.standard.string(forKey: Self.weatherTextKey) == nil {
                        self.update { $0.weather = "天气暂不可用" }
                    }
                    return
                }
                let text = "\(Self.weatherDescription(code.intValue)) \(Int(temperature.doubleValue.rounded()))°"
                UserDefaults.standard.set(text, forKey: Self.weatherTextKey)
                UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.weatherUpdatedKey)
                self.update { $0.weather = text }
            }
        }
        weatherTask?.resume()
    }

    private static func weatherDescription(_ code: Int) -> String {
        switch code {
        case 0: return "晴"
        case 1: return "少云"
        case 2, 3: return "多云"
        case 45, 48: return "雾"
        case 51...57: return "毛毛雨"
        case 61...67, 80...82: return "降雨"
        case 71...77, 85, 86: return "降雪"
        case 95...99: return "雷雨"
        default: return "天气"
        }
    }
}

enum InstrumentDashboardRenderer {
    private enum Alignment { case leading, center }

    static func makeOverlay(width: Int, height: Int, snapshot: InstrumentDashboardSnapshot) -> CGImage? {
        guard width > 0, height > 0 else { return nil }
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.union(
            CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue)
        )
        guard let context = CGContext(data: nil, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: colorSpace, bitmapInfo: bitmapInfo.rawValue) else { return nil }
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        context.setAllowsAntialiasing(true)
        context.setShouldAntialias(true)

        let w = CGFloat(width), h = CGFloat(height)
        // Screenshot-derived safe rectangle: x 20.5–80.6%, y 66.2–92.0%.
        let panel = CGRect(x: w * 0.205, y: h * 0.662, width: w * 0.601, height: h * 0.258)
        drawRounded(context, rect: panel, canvasHeight: h, radius: 12,
                    fill: color(0.025, 0.040, 0.060, 0.97),
                    stroke: color(0.18, 0.27, 0.36, 0.75), lineWidth: 1)

        let content = panel.insetBy(dx: 9, dy: 8)
        let gap: CGFloat = 6
        let topHeight: CGFloat = 53
        let cardWidth = (content.width - gap * 3) / 4
        let labels = ["时间", "天气", "连接状态", "手机电量"]
        let values = [snapshot.time, snapshot.weather, snapshot.connection, snapshot.battery]
        let sizes: [CGFloat] = [21, 17, 16, 20]
        let accents = [
            color(0.38, 0.75, 1.0, 1),
            color(1.0, 0.78, 0.35, 1),
            color(0.35, 0.82, 0.95, 1),
            snapshot.isCharging ? color(0.36, 0.88, 0.58, 1) : color(0.55, 0.75, 0.92, 1)
        ]

        for index in 0..<4 {
            let x = content.minX + CGFloat(index) * (cardWidth + gap)
            let rect = CGRect(x: x, y: content.minY, width: cardWidth, height: topHeight)
            drawRounded(context, rect: rect, canvasHeight: h, radius: 8,
                        fill: color(0.075, 0.115, 0.160, 0.98), stroke: nil, lineWidth: 0)
            drawDot(context, center: CGPoint(x: rect.minX + 11, y: rect.minY + 13),
                    canvasHeight: h, radius: 3, fill: accents[index])
            drawText(labels[index], in: CGRect(x: rect.minX + 19, y: rect.minY + 5,
                    width: rect.width - 25, height: 16), canvasHeight: h, fontSize: 9,
                    bold: false, color: color(0.60, 0.69, 0.78, 1), alignment: .leading, context: context)
            drawText(values[index], in: CGRect(x: rect.minX + 8, y: rect.minY + 23,
                    width: rect.width - 16, height: 25), canvasHeight: h, fontSize: sizes[index],
                    bold: true, color: color(0.96, 0.98, 1.0, 1), alignment: .center, context: context)
        }

        let musicY = content.minY + topHeight + gap
        let musicRect = CGRect(x: content.minX, y: musicY, width: content.width,
                               height: max(42, content.maxY - musicY))
        drawRounded(context, rect: musicRect, canvasHeight: h, radius: 8,
                    fill: color(0.075, 0.115, 0.160, 0.98), stroke: nil, lineWidth: 0)
        let iconRect = CGRect(x: musicRect.minX + 11, y: musicRect.midY - 17, width: 34, height: 34)
        drawRounded(context, rect: iconRect, canvasHeight: h, radius: 17,
                    fill: color(0.13, 0.30, 0.43, 1), stroke: nil, lineWidth: 0)
        drawText("♫", in: iconRect.insetBy(dx: 1, dy: 1), canvasHeight: h, fontSize: 23,
                 bold: true, color: color(0.90, 0.97, 1, 1), alignment: .center, context: context)
        drawText(snapshot.musicTitle, in: CGRect(x: iconRect.maxX + 11, y: musicRect.minY + 8,
                 width: musicRect.maxX - iconRect.maxX - 23, height: 23),
                 canvasHeight: h, fontSize: 16, bold: true,
                 color: color(0.96, 0.98, 1, 1), alignment: .leading, context: context)
        drawText(snapshot.musicArtist, in: CGRect(x: iconRect.maxX + 11, y: musicRect.minY + 34,
                 width: musicRect.maxX - iconRect.maxX - 23, height: 18),
                 canvasHeight: h, fontSize: 11, bold: false,
                 color: color(0.63, 0.72, 0.81, 1), alignment: .leading, context: context)
        return context.makeImage()
    }

    private static func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat) -> CGColor {
        CGColor(red: r, green: g, blue: b, alpha: a)
    }

    private static func cgRect(_ rect: CGRect, height: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: height - rect.maxY, width: rect.width, height: rect.height)
    }

    private static func drawRounded(_ context: CGContext, rect: CGRect, canvasHeight: CGFloat,
                                    radius: CGFloat, fill: CGColor, stroke: CGColor?, lineWidth: CGFloat) {
        let path = CGPath(roundedRect: cgRect(rect, height: canvasHeight),
                          cornerWidth: radius, cornerHeight: radius, transform: nil)
        context.addPath(path)
        context.setFillColor(fill)
        if let stroke {
            context.setStrokeColor(stroke)
            context.setLineWidth(lineWidth)
            context.drawPath(using: .fillStroke)
        } else {
            context.fillPath()
        }
    }

    private static func drawDot(_ context: CGContext, center: CGPoint, canvasHeight: CGFloat,
                                radius: CGFloat, fill: CGColor) {
        let rect = CGRect(x: center.x - radius, y: canvasHeight - center.y - radius,
                          width: radius * 2, height: radius * 2)
        context.setFillColor(fill)
        context.fillEllipse(in: rect)
    }

    private static func drawText(_ text: String, in rect: CGRect, canvasHeight: CGFloat,
                                 fontSize: CGFloat, bold: Bool, color: CGColor,
                                 alignment: Alignment, context: CGContext) {
        let fontName = (bold ? "PingFangSC-Semibold" : "PingFangSC-Regular") as CFString
        let font = CTFontCreateWithName(fontName, fontSize, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color
        ]
        var line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
        var lineWidth = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        if lineWidth > rect.width {
            let token = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: attributes))
            line = CTLineCreateTruncatedLine(line, rect.width, .end, token) ?? line
            lineWidth = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        }
        let x = alignment == .center ? rect.midX - lineWidth / 2 : rect.minX
        let baseline = canvasHeight - rect.maxY + (rect.height - (ascent + descent)) / 2 + descent
        context.textPosition = CGPoint(x: x, y: baseline)
        CTLineDraw(line, context)
    }
}
