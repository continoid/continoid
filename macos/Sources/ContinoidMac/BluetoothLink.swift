import CoreBluetooth
import Foundation

enum BluetoothPairingState { case idle, waiting, failed }

// Only advertise while the user is explicitly waiting. The suffix carries
// the system-assigned L2CAP PSM, never an identity or a pairing secret.
final class BluetoothListener: NSObject, CBPeripheralManagerDelegate {
    static let servicePrefix = "c4a84c19-1467-43a0-8cb3-803c710d"
    private var manager: CBPeripheralManager?
    private var port: CBL2CAPPSM?
    private var timeout: DispatchWorkItem?
    private var onResult: ((BluetoothLink?) -> Void)?

    func start(_ result: @escaping (BluetoothLink?) -> Void) {
        stop()
        onResult = result
        manager = CBPeripheralManager(delegate: self, queue: .main)
        let work = DispatchWorkItem { [weak self] in self?.finish(nil) }
        timeout = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 90, execute: work)
    }

    func stop() {
        timeout?.cancel()
        timeout = nil
        onResult = nil
        manager?.delegate = nil
        if let manager, manager.state == .poweredOn {
            manager.stopAdvertising()
            if let port { manager.unpublishL2CAPChannel(port) }
        }
        port = nil
        manager = nil
    }

    private func finish(_ link: BluetoothLink?) {
        let deliver = onResult
        stop()
        deliver?(link)
    }

    func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
        guard peripheral === manager else { return }
        switch peripheral.state {
        case .poweredOn: peripheral.publishL2CAPChannel(withEncryption: true)
        case .unknown, .resetting: break
        default: finish(nil)
        }
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, didPublishL2CAPChannel psm: CBL2CAPPSM, error: Error?) {
        guard peripheral === manager else { return }
        guard error == nil, psm > 0 else { finish(nil); return }
        port = psm
        let uuid = CBUUID(string: Self.servicePrefix + String(format: "%04x", Int(psm)))
        peripheral.startAdvertising([CBAdvertisementDataServiceUUIDsKey: [uuid]])
    }

    func peripheralManagerDidStartAdvertising(_ peripheral: CBPeripheralManager, error: Error?) {
        if peripheral === manager && error != nil { finish(nil) }
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, didOpen channel: CBL2CAPChannel?, error: Error?) {
        guard peripheral === manager, onResult != nil, error == nil,
              let channel, channel.psm == port else {
            channel?.inputStream.close()
            channel?.outputStream.close()
            return
        }
        // Unpublishing closes active L2CAP streams. Transfer ownership of the
        // PSM and manager to the link and only stop advertising at this point.
        peripheral.stopAdvertising()
        manager = nil
        port = nil
        finish(BluetoothLink(channel, manager: peripheral))
    }
}

// The main run loop owns both streams. Each receive consumes at most one
// chunk so the session's existing read backpressure also applies on Bluetooth.
final class BluetoothLink: NSObject, StreamDelegate, CBPeripheralManagerDelegate {
    private let channel: CBL2CAPChannel
    private let manager: CBPeripheralManager
    private var closed = false
    private var reader: ((Data?) -> Void)?
    private var pending = Data()
    private var completions: [(remaining: Int, done: (Bool) -> Void)] = []
    var onClose: (() -> Void)?

    init(_ channel: CBL2CAPChannel, manager: CBPeripheralManager) {
        self.channel = channel
        self.manager = manager
        super.init()
        manager.delegate = self
    }

    func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
        if peripheral.state != .poweredOn { close() }
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, didOpen extra: CBL2CAPChannel?, error: Error?) {
        extra?.inputStream.close()
        extra?.outputStream.close()
    }

    func open() {
        for stream in [channel.inputStream as Stream, channel.outputStream as Stream] {
            stream.delegate = self
            stream.schedule(in: .main, forMode: .common)
            stream.open()
        }
    }

    func receive(_ completion: @escaping (Data?) -> Void) {
        DispatchQueue.main.async {
            guard !self.closed else { completion(nil); return }
            self.reader = completion
            self.readAvailable()
        }
    }

    private func readAvailable() {
        guard let reader, channel.inputStream.hasBytesAvailable else { return }
        var bytes = [UInt8](repeating: 0, count: 4096)
        let count = channel.inputStream.read(&bytes, maxLength: bytes.count)
        guard count > 0 else { close(); return }
        self.reader = nil
        reader(Data(bytes.prefix(count)))
    }

    func send(_ bytes: Data, completion: @escaping (Bool) -> Void) {
        DispatchQueue.main.async {
            guard !self.closed, self.pending.count + bytes.count <= 4 * 1024 * 1024 else {
                completion(false)
                self.close()
                return
            }
            self.pending.append(bytes)
            self.completions.append((bytes.count, completion))
            self.flush()
        }
    }

    private func flush() {
        while !pending.isEmpty && channel.outputStream.hasSpaceAvailable {
            let limit = min(4096, completions[0].remaining)
            let count = pending.withUnsafeBytes { raw -> Int in
                guard let start = raw.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return channel.outputStream.write(start, maxLength: limit)
            }
            if count < 0 { close(); return }
            if count == 0 { return }
            pending.removeFirst(count)
            completions[0].remaining -= count
            if completions[0].remaining == 0 { completions.removeFirst().done(true) }
        }
    }

    func stream(_ stream: Stream, handle eventCode: Stream.Event) {
        guard !closed else { return }
        switch eventCode {
        case .hasSpaceAvailable: flush()
        case .hasBytesAvailable: readAvailable()
        case .errorOccurred, .endEncountered: close()
        default: break
        }
    }

    func close() {
        guard !closed else { return }
        closed = true
        for stream in [channel.inputStream as Stream, channel.outputStream as Stream] {
            stream.delegate = nil
            stream.remove(from: .main, forMode: .common)
            stream.close()
        }
        manager.delegate = nil
        if manager.state == .poweredOn { manager.unpublishL2CAPChannel(channel.psm) }
        pending.removeAll()
        completions.forEach { $0.done(false) }
        completions.removeAll()
        reader = nil
        let handler = onClose
        onClose = nil
        DispatchQueue.main.async { handler?() }
    }
}
