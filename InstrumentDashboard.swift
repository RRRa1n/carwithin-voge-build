import Foundation
import CoreGraphics
import CoreLocation
import CoreText
import UIKit

enum DashboardMetric: String, CaseIterable {
    case weather, uv, heading, altitude, duration, distance, average, speed, humidity, wind
    var title: String {
        switch self {
        case .weather: return "天气"
        case .uv: return "紫外线 UV"
        case .heading: return "指南针"
        case .altitude: return "GPS 海拔"
        case .duration: return "骑行时长"
        case .distance: return "行驶里程"
        case .average: return "平均速度"
        case .speed: return "GPS 实时速度"
        case .humidity: return "湿度"
        case .wind: return "风速"
        }
    }
    func value(_ s: InstrumentDashboardSnapshot) -> String {
        switch self {
        case .weather: return s.weather
        case .uv: return s.uv
        case .heading: return s.heading
        case .altitude: return s.altitude
        case .duration: return s.duration
        case .distance: return s.distance
        case .average: return s.average
        case .speed: return s.speed
        case .humidity: return s.humidity
        case .wind: return s.wind
        }
    }
}

enum DashboardPreset: String, CaseIterable {
    case combined, ride, environment, custom, hidden
    var title: String {
        switch self {
        case .combined: return "综合"
        case .ride: return "骑行"
        case .environment: return "环境"
        case .custom: return "自定义"
        case .hidden: return "隐藏"
        }
    }
    var metrics: [DashboardMetric] {
        switch self {
        case .combined: return [.weather, .uv, .heading, .altitude, .duration, .distance, .average]
        case .ride: return [.duration, .distance, .speed, .average]
        case .environment: return [.weather, .uv, .heading, .altitude, .humidity, .wind]
        case .custom, .hidden: return []
        }
    }
}

struct InstrumentDashboardSnapshot: Equatable {
    var revision = 0
    var weather = "天气 --"
    var uv = "--"
    var heading = "--"
    var altitude = "-- m"
    var duration = "--:--"
    var distance = "-- km"
    var average = "-- km/h"
    var speed = "-- km/h"
    var humidity = "--%"
    var wind = "-- km/h"
    var preset: DashboardPreset = .combined
    var customMetrics: [DashboardMetric] = DashboardPreset.combined.metrics
    var demo = false
    var demoSeconds = 0
    var metrics: [DashboardMetric] {
        preset == .custom ? customMetrics : preset.metrics
    }
}

final class InstrumentDashboardCenter: NSObject, CLLocationManagerDelegate {
    static let shared = InstrumentDashboardCenter()
    private let lock = NSLock()
    private var state = InstrumentDashboardSnapshot()
    private let locationManager = CLLocationManager()
    private var timer: Timer?
    private var weatherTask: URLSessionDataTask?
    private var active = false
    private var generation = 0
    private var startedAt: TimeInterval?
    private var previous: CLLocation?
    private var distance: Double = 0
    private var lastFixAt: Date?
    private var lastHeadingAt: Date?
    private var lastWeatherAttempt = Date.distantPast
    private let cacheKey = "ds625xDashboardCustomWeather"
    private let cacheDateKey = "ds625xDashboardCustomWeatherDate"

    private override init() {
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyBest
        locationManager.distanceFilter = kCLDistanceFilterNone
        locationManager.activityType = .automotiveNavigation
        locationManager.headingFilter = 5
        locationManager.pausesLocationUpdatesAutomatically = false
    }

    func snapshot() -> InstrumentDashboardSnapshot {
        lock.lock()
        defer { lock.unlock() }
        var result = state
        result.demo = false
        return result
    }

    // Only the phone preview receives the simulated copy. The vehicle encoder
    // continues to call snapshot(), which contains actual measurements only.
    func previewSnapshot() -> InstrumentDashboardSnapshot {
        lock.lock()
        var result = state
        lock.unlock()
        guard result.demo else { return result }
        let seconds = result.demoSeconds
        let speed = 36 + (seconds % 15)
        result.weather = "晴 26°"
        result.uv = "3.2"
        result.heading = "东北 45°"
        result.altitude = "128 m"
        result.humidity = "58%"
        result.wind = "12 km/h"
        result.duration = String(format: "%02d:%02d:%02d", seconds / 3600, (seconds / 60) % 60, seconds % 60)
        result.distance = String(format: "%.1f km", Double(seconds) * 42 / 3600)
        result.speed = "\(speed) km/h"
        result.average = "42.0 km/h"
        return result
    }

    func setPreset(_ preset: DashboardPreset) {
        UserDefaults.standard.set(preset.rawValue, forKey: "ds625xDashboardPreset")
        update { $0.preset = preset }
    }

    func cyclePreset() {
        let presets = DashboardPreset.allCases
        let index = presets.firstIndex(of: snapshot().preset) ?? 0
        setPreset(presets[(index + 1) % presets.count])
    }

    @discardableResult func toggleMetric(_ metric: DashboardMetric) -> Bool {
        var metrics = snapshot().customMetrics
        if let index = metrics.firstIndex(of: metric) {
            guard metrics.count > 1 else { return false }
            metrics.remove(at: index)
        } else {
            guard metrics.count < 7 else { return false }
            metrics.append(metric)
        }
        UserDefaults.standard.set(metrics.map(\.rawValue), forKey: "ds625xDashboardCustomMetrics")
        UserDefaults.standard.set(DashboardPreset.custom.rawValue, forKey: "ds625xDashboardPreset")
        update { $0.customMetrics = metrics; $0.preset = .custom }
        return true
    }

    func toggleDemo() {
        update { $0.demo.toggle(); $0.demoSeconds = 0 }
    }

    func startTripManually() {
        guard active, startedAt == nil else { return }
        startedAt = ProcessInfo.processInfo.systemUptime
        tick()
    }

    func resetTrip() {
        startedAt = nil
        distance = 0
        previous = nil
        update { $0.duration = "--:--"; $0.distance = "-- km"; $0.average = "-- km/h" }
        tick()
    }

    private func update(_ change: (inout InstrumentDashboardSnapshot) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        var next = state
        change(&next)
        if next != state {
            next.revision = state.revision &+ 1
            state = next
        }
    }

    func start() {
        if !Thread.isMainThread { DispatchQueue.main.async { [weak self] in self?.start() }; return }
        guard !active else { return }
        active = true
        generation &+= 1
        startedAt = nil
        distance = 0
        previous = nil
        lastFixAt = nil
        lastHeadingAt = nil
        lastWeatherAttempt = Date.distantPast
        update { value in
            let revision = value.revision
            value = InstrumentDashboardSnapshot()
            value.revision = revision
            value.preset = UserDefaults.standard.string(forKey: "ds625xDashboardPreset").flatMap(DashboardPreset.init(rawValue:)) ?? .combined
            if let raw = UserDefaults.standard.stringArray(forKey: "ds625xDashboardCustomMetrics") {
                var metrics: [DashboardMetric] = []
                for metric in raw.compactMap(DashboardMetric.init(rawValue:)) where !metrics.contains(metric) {
                    metrics.append(metric)
                }
                if !metrics.isEmpty { value.customMetrics = Array(metrics.prefix(7)) }
            }
        }
        loadWeatherCache()
        configureLocation()
        let next = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(next, forMode: .common)
        timer = next
    }

    func stop() {
        if !Thread.isMainThread { DispatchQueue.main.async { [weak self] in self?.stop() }; return }
        guard active else { return }
        active = false
        generation &+= 1
        timer?.invalidate(); timer = nil
        locationManager.stopUpdatingLocation()
        locationManager.stopUpdatingHeading()
        locationManager.allowsBackgroundLocationUpdates = false
        weatherTask?.cancel(); weatherTask = nil
        previous = nil
        update { $0.demo = false; $0.demoSeconds = 0 }
    }

    // Existing controller callback is retained; trip data comes exclusively from GPS.
    func setConnectionStatus(_ message: String) {}

    private func configureLocation() {
        guard active else { return }
        switch locationManager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            locationManager.allowsBackgroundLocationUpdates = true
            locationManager.showsBackgroundLocationIndicator = true
            locationManager.startUpdatingLocation()
            if CLLocationManager.headingAvailable() { locationManager.startUpdatingHeading() }
        case .notDetermined:
            locationManager.requestWhenInUseAuthorization()
        default:
            locationManager.stopUpdatingLocation()
            locationManager.stopUpdatingHeading()
            locationManager.allowsBackgroundLocationUpdates = false
            previous = nil
            lastFixAt = nil
            lastHeadingAt = nil
            update { $0.heading = "--"; $0.altitude = "-- m"; $0.distance = "-- km"; $0.average = "-- km/h" }
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        configureLocation()
    }

    func locationManagerShouldDisplayHeadingCalibration(_ manager: CLLocationManager) -> Bool {
        active
    }

    func locationManager(_ manager: CLLocationManager, didUpdateHeading heading: CLHeading) {
        guard active, heading.headingAccuracy >= 0, heading.headingAccuracy <= 35 else {
            lastHeadingAt = nil
            update { $0.heading = "待校准" }
            return
        }
        let degrees = heading.trueHeading >= 0 ? heading.trueHeading : heading.magneticHeading
        guard degrees.isFinite, degrees >= 0 else { return }
        lastHeadingAt = Date()
        showHeading(degrees, suffix: heading.trueHeading >= 0 ? "" : " 磁")
    }

    private func showHeading(_ degrees: Double, suffix: String) {
        let angle = Int(degrees.rounded()) % 360
        let names = ["北", "东北", "东", "东南", "南", "西南", "西", "西北"]
        let name = names[Int((degrees + 22.5) / 45) % 8]
        update { $0.heading = "\(name) \(angle)°\(suffix)" }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard active else { return }
        for location in locations {
            guard abs(location.timestamp.timeIntervalSinceNow) < 15,
                  location.horizontalAccuracy >= 0, location.horizontalAccuracy <= 40 else { continue }
            lastFixAt = Date()
            update { $0.speed = location.speed >= 0 && location.speed.isFinite ? String(format: "%.1f km/h", location.speed * 3.6) : "-- km/h" }
            if location.verticalAccuracy >= 0, location.verticalAccuracy <= 50, location.altitude.isFinite {
                update { $0.altitude = "\(Int(location.altitude.rounded())) m" }
            } else { update { $0.altitude = "-- m" } }
            if location.speed >= 2, location.course >= 0, location.course.isFinite,
               lastHeadingAt.map({ Date().timeIntervalSince($0) > 5 }) ?? true {
                showHeading(location.course, suffix: " 航")
            }
            // Start only once movement is observed. Do not integrate stationary GPS noise.
            if location.speed >= 1.5, startedAt == nil {
                startedAt = ProcessInfo.processInfo.systemUptime
            }
            if let previous {
                let dt = location.timestamp.timeIntervalSince(previous.timestamp)
                let segment = location.distance(from: previous)
                if dt > 0, dt <= 15, location.speed >= 1.5, previous.speed >= 1.5,
                   segment >= 2, segment / dt <= 85, startedAt != nil {
                    distance += segment
                }
            }
            previous = location
            fetchWeatherIfNeeded(location)
        }
        tick()
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        previous = nil
        lastFixAt = nil
        update { $0.altitude = "-- m" }
    }

    private func tick() {
        guard active else { return }
        let fresh = lastFixAt.map { Date().timeIntervalSince($0) < 15 } ?? false
        if !fresh { previous = nil }
        let seconds = startedAt.map { max(0, Int(ProcessInfo.processInfo.systemUptime - $0)) } ?? 0
        let duration = String(format: "%02d:%02d:%02d", seconds / 3600, (seconds / 60) % 60, seconds % 60)
        let km = distance / 1000
        update {
            $0.duration = startedAt == nil ? "--:--" : duration
            $0.distance = fresh || startedAt != nil ? String(format: "%.1f km", km) : "-- km"
            $0.average = seconds > 0 ? String(format: "%.1f km/h", km * 3600 / Double(seconds)) : "-- km/h"
            if $0.demo { $0.demoSeconds += 1 }
            if !fresh { $0.altitude = "-- m"; $0.speed = "-- km/h" }
            if !fresh && (lastHeadingAt.map { Date().timeIntervalSince($0) > 15 } ?? true) { $0.heading = "--" }
        }
        loadWeatherCache()
    }

    private func loadWeatherCache() {
        let defaults = UserDefaults.standard
        guard let values = defaults.stringArray(forKey: cacheKey), values.count == 4 else { return }
        let age = Date().timeIntervalSince1970 - defaults.double(forKey: cacheDateKey)
        guard age >= 0 else { return }
        update {
            $0.weather = age < 1800 ? values[0] : values[0] + " 旧"
            $0.uv = age < 1800 ? values[1] : "--"
            $0.humidity = age < 1800 ? values[2] : "--%"
            $0.wind = age < 1800 ? values[3] : "-- km/h"
        }
    }

    private func fetchWeatherIfNeeded(_ location: CLLocation) {
        guard active, weatherTask == nil, Date().timeIntervalSince(lastWeatherAttempt) > 600 else { return }
        let age = Date().timeIntervalSince1970 - UserDefaults.standard.double(forKey: cacheDateKey)
        guard age >= 1800 || age < 0 else { return }
        lastWeatherAttempt = Date()
        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")
        components?.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), location.coordinate.latitude)),
            URLQueryItem(name: "longitude", value: String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), location.coordinate.longitude)),
            URLQueryItem(name: "current", value: "temperature_2m,weather_code,relative_humidity_2m,wind_speed_10m"),
            URLQueryItem(name: "hourly", value: "uv_index"),
            URLQueryItem(name: "timeformat", value: "unixtime"),
            URLQueryItem(name: "timezone", value: "GMT"),
            URLQueryItem(name: "forecast_days", value: "2")
        ]
        guard let url = components?.url else { return }
        let token = generation
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        weatherTask = URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            DispatchQueue.main.async {
                guard let self, self.active, self.generation == token else { return }
                self.weatherTask = nil
                guard error == nil, (response as? HTTPURLResponse)?.statusCode == 200,
                      let data, let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let current = root["current"] as? [String: Any],
                      let temperature = current["temperature_2m"] as? NSNumber,
                      let code = current["weather_code"] as? NSNumber else { return }
                let weather = "\(Self.weatherDescription(code.intValue)) \(Int(temperature.doubleValue.rounded()))°"
                var uv = "--"
                if let hourly = root["hourly"] as? [String: Any],
                   let times = hourly["time"] as? [Double], let values = hourly["uv_index"] as? [Any],
                   let index = times.lastIndex(where: { $0 <= Date().timeIntervalSince1970 }),
                   index < values.count, Date().timeIntervalSince1970 - times[index] < 3600,
                   let number = values[index] as? NSNumber, number.doubleValue.isFinite, number.doubleValue >= 0 {
                    uv = String(format: "%.1f", number.doubleValue)
                }
                let humidity = (current["relative_humidity_2m"] as? NSNumber).map { "\($0.intValue)%" } ?? "--%"
                let wind = (current["wind_speed_10m"] as? NSNumber).map { String(format: "%.1f km/h", $0.doubleValue) } ?? "-- km/h"
                UserDefaults.standard.set([weather, uv, humidity, wind], forKey: self.cacheKey)
                UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: self.cacheDateKey)
                self.loadWeatherCache()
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
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.union(
            CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue))
        guard let context = CGContext(data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: bitmapInfo.rawValue) else { return nil }
        let w = CGFloat(width), h = CGFloat(height)
        context.clear(CGRect(x: 0, y: 0, width: w, height: h))
        let metrics = snapshot.metrics
        guard !metrics.isEmpty else { return context.makeImage() }
        // Centered conservative zone, exclusively below the top two thirds.
        let panel = CGRect(x: w * 0.27, y: h * 0.68, width: w * 0.46, height: h * 0.225)
        context.clip(to: cgRect(panel, height: h))
        drawRounded(context, rect: panel, canvasHeight: h, radius: 10,
                    fill: color(0.025, 0.040, 0.060, 0.97), stroke: nil, lineWidth: 0)
        var content = panel.insetBy(dx: w * 0.007, dy: h * 0.012)
        let gap = w * 0.005
        let scale = min(w / 1024, h / 608)
        if snapshot.demo {
            drawText("手机演示 · 非真实", in: CGRect(x: content.minX, y: content.minY, width: content.width, height: 16 * scale),
                     canvasHeight: h, fontSize: 12 * scale, bold: true, color: color(1, 0.75, 0.35, 1),
                     alignment: .center, context: context)
            content.origin.y += 17 * scale
            content.size.height -= 17 * scale
        }
        func cell(_ label: String, _ value: String, _ rect: CGRect, _ size: CGFloat) {
            drawRounded(context, rect: rect, canvasHeight: h, radius: 7 * scale,
                        fill: color(0.075, 0.115, 0.160, 0.98), stroke: nil, lineWidth: 0)
            drawText(label, in: CGRect(x: rect.minX + 3, y: rect.minY + 3,
                     width: rect.width - 6, height: rect.height * 0.32),
                     canvasHeight: h, fontSize: 11 * scale, bold: false,
                     color: color(0.65, 0.79, 0.91, 1), alignment: .center, context: context)
            drawText(value, in: CGRect(x: rect.minX + 3, y: rect.minY + rect.height * 0.36,
                     width: rect.width - 6, height: rect.height * 0.58),
                     canvasHeight: h, fontSize: size * scale, bold: true,
                     color: color(0.96, 0.98, 1, 1), alignment: .center, context: context)
        }
        let firstCount = metrics.count > 4 ? 4 : (metrics.count + 1) / 2
        let rows = metrics.count > 1 ? [Array(metrics.prefix(firstCount)), Array(metrics.dropFirst(firstCount))] : [metrics]
        let rowHeight = (content.height - gap * CGFloat(rows.count - 1)) / CGFloat(rows.count)
        for (rowIndex, items) in rows.enumerated() where !items.isEmpty {
            let cardWidth = (content.width - gap * CGFloat(items.count - 1)) / CGFloat(items.count)
            for (index, metric) in items.enumerated() {
                cell(metric.title, metric.value(snapshot),
                     CGRect(x: content.minX + CGFloat(index) * (cardWidth + gap),
                            y: content.minY + CGFloat(rowIndex) * (rowHeight + gap),
                            width: cardWidth, height: rowHeight), items.count >= 4 ? 16 : 18)
            }
        }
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

final class DashboardSettingsViewController: UITableViewController {
    var onChange: (() -> Void)?
    private let center = InstrumentDashboardCenter.shared

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "信息栏设置"
        navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .done, target: self, action: #selector(closeSettings))
    }
    @objc private func closeSettings() { dismiss(animated: true) }

    override func numberOfSections(in tableView: UITableView) -> Int { 3 }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch section {
        case 0: return DashboardPreset.allCases.count
        case 1: return DashboardMetric.allCases.count
        default: return 3
        }
    }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch section {
        case 0: return "实时切换预设"
        case 1: return "自定义项目（选择 1–7 项，按选择顺序排列）"
        default: return "预览与骑行"
        }
    }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        let snapshot = center.snapshot()
        switch indexPath.section {
        case 0:
            let preset = DashboardPreset.allCases[indexPath.row]
            cell.textLabel?.text = preset.title
            cell.accessoryType = snapshot.preset == preset ? .checkmark : .none
        case 1:
            let metric = DashboardMetric.allCases[indexPath.row]
            cell.textLabel?.text = metric.title
            cell.accessoryType = snapshot.customMetrics.contains(metric) ? .checkmark : .none
        default:
            let demo = center.previewSnapshot().demo
            cell.textLabel?.text = [demo ? "关闭手机演示" : "开启手机演示（仅本机）", "手动开始骑行计时", "重置骑行统计"][indexPath.row]
        }
        return cell
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        switch indexPath.section {
        case 0:
            center.setPreset(DashboardPreset.allCases[indexPath.row])
        case 1:
            if !center.toggleMetric(DashboardMetric.allCases[indexPath.row]) {
                let alert = UIAlertController(title: "请选择 1–7 项", message: "先取消一个项目，或至少保留一个项目。", preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "确定", style: .default))
                present(alert, animated: true)
            }
        default:
            switch indexPath.row {
            case 0: center.toggleDemo()
            case 1: center.startTripManually()
            default:
                let alert = UIAlertController(title: "重置本次骑行？", message: "清除当前时长、里程及平均速度。", preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "取消", style: .cancel))
                alert.addAction(UIAlertAction(title: "重置", style: .destructive) { [weak self] _ in
                    self?.center.resetTrip()
                })
                present(alert, animated: true)
            }
        }
        onChange?()
        tableView.reloadData()
    }
}
