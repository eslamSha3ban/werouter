import SwiftUI

/// Counts transferred bytes and keeps each stream busy until stopped.
final class Meter: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var total: Int64 = 0
    private var running = true
    private let upload: Bool
    private let body = Data(count: 4_000_000)

    init(upload: Bool) { self.upload = upload }

    var bytes: Int64 { lock.withLock { total } }
    func stop() { lock.withLock { running = false } }
    private func add(_ n: Int64) { lock.withLock { total += n } }

    func start(in session: URLSession) {
        guard lock.withLock({ running }) else { return }
        if upload {
            var request = URLRequest(url: URL(string: "https://speed.cloudflare.com/__up")!)
            request.httpMethod = "POST"
            session.uploadTask(with: request, from: body).resume()
        } else {
            session.dataTask(with: URL(string: "https://speed.cloudflare.com/__down?bytes=25000000")!).resume()
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        if !upload, (dataTask.response as? HTTPURLResponse)?.statusCode == 200 { add(Int64(data.count)) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        if upload { add(bytesSent) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if error == nil, (task.response as? HTTPURLResponse)?.statusCode == 200 { start(in: session) }
    }
}

@MainActor
final class SpeedTest: ObservableObject {
    @Published var phase = ""
    @Published var live = 0.0
    @Published var ping: Double?
    @Published var jitter: Double?
    @Published var down: Double?
    @Published var up: Double?
    @Published var running = false

    var finished: ((Double?, Double?, Double?) -> Void)?

    func start() {
        guard !running else { return }
        running = true
        ping = nil; jitter = nil; down = nil; up = nil
        Task {
            phase = tr("بقيس الـ Ping", "Testing ping")
            await latency()
            phase = tr("بقيس التحميل", "Testing download")
            down = await throughput(upload: false)
            phase = tr("بقيس الرفع", "Testing upload")
            up = await throughput(upload: true)
            phase = down == nil ? tr("القياس فشل، جرب تاني", "Test failed, try again") : ""
            live = 0
            running = false
            if down != nil { finished?(down, up, ping) }
        }
    }

    private func latency() async {
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        var samples: [Double] = []
        for i in 0..<9 {
            let start = Date()
            let url = URL(string: "https://speed.cloudflare.com/__down?bytes=0")!
            guard (try? await session.data(from: url)) != nil else { continue }
            if i > 0 { samples.append(Date().timeIntervalSince(start) * 1000) }
        }
        guard samples.count > 1 else { return }
        ping = samples.sorted()[samples.count / 2]
        let steps = zip(samples, samples.dropFirst()).map { abs($0 - $1) }
        jitter = steps.reduce(0, +) / Double(steps.count)
    }

    /// Four parallel streams for 10 seconds; the first 2 seconds of ramp-up are ignored.
    private func throughput(upload: Bool) async -> Double? {
        let meter = Meter(upload: upload)
        let config = URLSessionConfiguration.ephemeral
        config.httpMaximumConnectionsPerHost = 4
        let session = URLSession(configuration: config, delegate: meter, delegateQueue: nil)
        defer { meter.stop(); session.invalidateAndCancel() }
        for _ in 0..<4 { meter.start(in: session) }

        let begin = Date()
        var warm: (time: Date, bytes: Int64)?
        var last = (time: begin, bytes: Int64(0))
        while Date().timeIntervalSince(begin) < 10 {
            try? await Task.sleep(for: .milliseconds(300))
            let now = (time: Date(), bytes: meter.bytes)
            live = Double(now.bytes - last.bytes) * 8 / 1_000_000 / now.time.timeIntervalSince(last.time)
            last = now
            if warm == nil && now.time.timeIntervalSince(begin) >= 2 { warm = now }
        }
        guard let warm, last.bytes > warm.bytes else { return nil }
        return Double(last.bytes - warm.bytes) * 8 / 1_000_000 / last.time.timeIntervalSince(warm.time)
    }
}

