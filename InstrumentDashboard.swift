import Foundation
import CoreGraphics
import CoreLocation
import CoreText
import UIKit

struct InstrumentDashboardSnapshot: Equatable {
    var revision = 0
    var weather = "天气 --"
    var uv = "--"
    var heading = "--"
    var altitude = "-- m"
    var duration = "--:--"
    var distance = "-- km"
    var average = "-- km/h"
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
    private let cacheKey = "ds625xDashboardV2Weather"
    private let cacheDateKey = "ds625xDashboardV2WeatherDate"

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
        return state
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
            if !fresh { $0.altitude = "-- m" }
            if !fresh && (lastHeadingAt.map { Date().timeIntervalSince($0) > 15 } ?? true) { $0.heading = "--" }
        }
        loadWeatherCache()
    }

    private func loadWeatherCache() {
        let defaults = UserDefaults.standard
        guard let values = defaults.stringArray(forKey: cacheKey), values.count == 2 else { return }
        let age = Date().timeIntervalSince1970 - defaults.double(forKey: cacheDateKey)
        guard age >= 0 else { return }
        update {
            $0.weather = age < 1800 ? values[0] : values[0] + " 旧"
            $0.uv = age < 1800 ? values[1] : "--"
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
            URLQueryItem(name: "current", value: "temperature_2m,weather_code"),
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
                UserDefaults.standard.set([weather, uv], forKey: self.cacheKey)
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
        // Centered conservative zone, exclusively below the top two thirds.
        let panel = CGRect(x: w * 0.27, y: h * 0.68, width: w * 0.46, height: h * 0.225)
        context.clip(to: cgRect(panel, height: h))
        drawRounded(context, rect: panel, canvasHeight: h, radius: 10,
                    fill: color(0.025, 0.040, 0.060, 0.97), stroke: nil, lineWidth: 0)
        let content = panel.insetBy(dx: w * 0.007, dy: h * 0.012)
        let gap = w * 0.005
        let row = content.height * 0.44
        let card = (content.width - gap * 3) / 4
        let labels = ["天气", "紫外线 UV", "指南针", "GPS 海拔"]
        let values = [snapshot.weather, snapshot.uv, snapshot.heading, snapshot.altitude]
        let bottomLabels = ["骑行时长", "行驶里程", "平均速度"]
        let bottomValues = [snapshot.duration, snapshot.distance, snapshot.average]
        let scale = min(w / 1024, h / 608)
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
        for index in 0..<4 {
            cell(labels[index], values[index], CGRect(x: content.minX + CGFloat(index) * (card + gap),
                 y: content.minY, width: card, height: row), 16)
        }
        let bottomWidth = (content.width - gap * 2) / 3
        let bottomY = content.minY + row + gap
        for index in 0..<3 {
            cell(bottomLabels[index], bottomValues[index],
                 CGRect(x: content.minX + CGFloat(index) * (bottomWidth + gap), y: bottomY,
                        width: bottomWidth, height: content.maxY - bottomY), 18)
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
