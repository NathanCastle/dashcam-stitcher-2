import AVFoundation
import DashcamCore
import Testing
@testable import DashcamMedia

/// Trees and leaves, more or less: the same scattered shapes every time, turned and shifted.
private func scene(turned degrees: Double = 0, down shift: Double = 0) throws -> CVPixelBuffer {
    let width = 768, height = 400
    var buffer: CVPixelBuffer?
    CVPixelBufferCreate(
        nil, width, height, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
    let picture = try #require(buffer)
    CVPixelBufferLockBaseAddress(picture, [])
    defer { CVPixelBufferUnlockBaseAddress(picture, []) }
    let context = try #require(CGContext(
        data: CVPixelBufferGetBaseAddress(picture), width: width, height: height, bitsPerComponent: 8,
        bytesPerRow: CVPixelBufferGetBytesPerRow(picture), space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue))
    context.setFillColor(gray: 0.5, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    context.translateBy(x: 384, y: 200 - shift)
    context.rotate(by: degrees * .pi / 180)
    var seed: UInt64 = 7
    func random(_ range: ClosedRange<Double>) -> Double {
        seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return range.lowerBound + Double(seed >> 33) / Double(1 << 31) * (range.upperBound - range.lowerBound)
    }
    for _ in 0..<900 {
        context.setFillColor(gray: random(0...1), alpha: 1)
        context.fill(CGRect(x: random(-500 ... 480), y: random(-320 ... 300), width: random(4...30), height: random(4...50)))
    }
    return picture
}

@Test func turnsAndDipsAreMeasured() throws {
    let level = try scene()
    let still = try #require(MotionMeter.change(from: level, to: scene()))
    #expect(abs(still.roll) < 0.05 && abs(still.pitch) < 0.05, "\(still)")
    let left = try #require(MotionMeter.change(from: level, to: scene(turned: 2)))
    let right = try #require(MotionMeter.change(from: level, to: scene(turned: -2)))
    #expect(abs(abs(left.roll) - 2) < 0.2 && abs(left.roll + right.roll) < 0.2, "\(left) \(right)")
    let dip = try #require(MotionMeter.change(from: level, to: scene(down: 10)))
    #expect(abs(abs(dip.pitch) - 1.46) < 0.15 && abs(dip.roll) < 0.1, "\(dip)")
}

private func bigEndian(_ number: Int) -> Data { withUnsafeBytes(of: UInt32(number).bigEndian) { Data($0) } }
private func box(_ name: String, _ contents: Data) -> Data { bigEndian(contents.count + 8) + Data(name.utf8) + contents }

@Test func speedIsReadFromMiofiveFiles() throws {
    func record(_ knots: String) -> Data {
        let text = "$GPSDATA,20261213,193156,N,4300.000000,W,7100.000000,\(knots),125.120003,45.783000,GPSEND"
        let data = bigEndian(16384) + Data("freeGPS ".utf8) + Data([0xB4, 0, 0, 0, 0x20]) + Data(text.utf8)
        return data + Data(count: 512 - data.count)
    }
    func file(_ records: [Data]) throws -> URL {
        let start = box("ftyp", Data(count: 20))
        let movieSize = 8 + 8 + 8 + records.count * 8
        var list = Data([0, 0, 1, 1]) + bigEndian(records.count)
        for index in records.indices { list += bigEndian(start.count + movieSize + 8 + index * 512) + bigEndian(512) }
        let url = FileManager.default.temporaryDirectory.appending(path: "dashcam-gps-\(UUID()).mp4")
        try (start + box("moov", box("gps ", list)) + box("mdat", records.reduce(Data(), +))).write(to: url)
        return url
    }
    let good = try file([record("10.000000"), record("0.000000")])
    let odd = try file([record("10.000000"), Data(count: 512)])
    defer { for url in [good, odd] { try? FileManager.default.removeItem(at: url) } }
    let log = try #require(SpeedLog(url: good))
    #expect(log.speeds.count == 2 && abs(log.speeds[0] - 5.14444) < 0.001 && log.speeds[1] == 0)
    #expect(log.speed(at: 0.9) == log.speeds[0] && log.speed(at: 99) == 0)
    #expect(SpeedLog(url: odd) == nil)
    #expect(SpeedLog(url: URL(filePath: #filePath)) == nil)
}

/// Set `SHOW_ACTION` to clips' paths, separated by colons, to print what's found in them.
@Test(.enabled(if: ProcessInfo.processInfo.environment["SHOW_ACTION"] != nil))
func realFootageHasAction() async throws {
    let store = ClipStore()
    for path in ProcessInfo.processInfo.environment["SHOW_ACTION"]!.split(separator: ":") {
        let root = UUID()
        await store.setRoot(root, url: URL(filePath: String(path)))
        let clip = try await store.clip(at: ClipLocation(rootID: root, path: ""))
        let started = ContinuousClock.now
        let movement = try await MotionMeter.movement(in: clip)
        print(path.suffix(11), "took", ContinuousClock.now - started)
        print("  ", String(movement.map { Array(" .:-=+*#%@")[Int($0 * 9)] }))
        guard #available(macOS 27, iOS 27, *), let spotter = WaterSpotter() else { continue }
        let looked = ContinuousClock.now
        print("   water at", try await spotter.water(in: clip))
        print("   looking took", ContinuousClock.now - looked)
    }
}
