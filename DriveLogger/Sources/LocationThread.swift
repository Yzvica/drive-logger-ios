import Foundation

/// 位置の受け取り専用のスレッド。CLLocationManager は「作ったスレッドの RunLoop」で位置を届けるので、
/// このスレッドの上で作ると、メインスレッド(画面の処理)が固まっても位置の受け取りと書き込みが続く。
/// 2026-11-18 は画面の描き直しでメインスレッドが止まり、加速度(専用キュー)は約97秒続いたのに、
/// 位置はメインに届くので同時に止まり、そのまま iOS に終了された
final class LocationThread: Thread {
    private var runLoop: CFRunLoop?
    private let ready = DispatchSemaphore(value: 0)

    override init() {
        super.init()
        name = "recorder.location"
        qualityOfService = .userInitiated
        start()
        ready.wait()
    }

    override func main() {
        runLoop = CFRunLoopGetCurrent()
        // 何も登録されていない RunLoop はすぐ抜けるので、ポートを1つ置いて回り続けさせる
        RunLoop.current.add(NSMachPort(), forMode: .default)
        ready.signal()
        while true {
            autoreleasepool {
                _ = RunLoop.current.run(mode: .default, before: .distantFuture)
            }
        }
    }

    /// このスレッドで順番に実行する(呼んだ側は待たない)
    func async(_ body: @escaping () -> Void) {
        guard let rl = runLoop else { return }
        CFRunLoopPerformBlock(rl, CFRunLoopMode.defaultMode.rawValue, body)
        CFRunLoopWakeUp(rl)
    }

    /// このスレッドで実行して、終わるまで待つ
    func sync<T>(_ body: @escaping () -> T) -> T {
        if Thread.current === self { return body() }
        var result: T?
        let done = DispatchSemaphore(value: 0)
        async {
            result = body()
            done.signal()
        }
        done.wait()
        return result!
    }
}
