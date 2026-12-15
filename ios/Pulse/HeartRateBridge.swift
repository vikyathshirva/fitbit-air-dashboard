import Combine
import CoreBluetooth
import WebKit

/// A single foreground Heart Rate Service connection. Create the central only
/// on a Fitbit request so preview and Watch users never get a Bluetooth prompt.
final class HeartRateBridge: NSObject, ObservableObject, WKScriptMessageHandlerWithReply {
    struct Sensor: Identifiable {
        let peripheral: CBPeripheral
        let name: String
        var id: UUID { peripheral.identifier }
    }

    weak var webView: WKWebView?
    @Published private(set) var sensors: [Sensor] = []
    @Published private(set) var isScanning = false

    private let heartRate = CBUUID(string: "180D")
    private let measurement = CBUUID(string: "2A37")
    private var manager: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var streaming = false
    private var pending: ((Any?, String?) -> Void)?
    private var timeout: DispatchWorkItem?

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        guard message.frameInfo.isMainFrame, let command = message.body as? String else {
            replyHandler(nil, "Invalid Bluetooth request.")
            return
        }
        switch command {
        case "scan" where manager == nil:
            pending = replyHandler
            isScanning = true
            armTimeout("No sensor selected. Enable Share heart rate on your Fitbit Air and try again.")
            manager = CBCentralManager(delegate: self, queue: .main)
        case "connect" where pending == nil && !streaming:
            guard let manager, manager.state == .poweredOn, let peripheral else {
                replyHandler(nil, "Select a heart rate sensor and try again.")
                reset()
                return
            }
            pending = replyHandler
            armTimeout("The sensor did not finish connecting.")
            manager.connect(peripheral)
        case "disconnect":
            reset()
            replyHandler(nil, nil)
        default:
            replyHandler(nil, "A Bluetooth request is already in progress.")
        }
    }

    func choose(_ sensor: Sensor) {
        guard isScanning else { return }
        manager?.stopScan()
        isScanning = false
        peripheral = sensor.peripheral
        sensors.removeAll()
        resolve()
    }

    func cancelScan() {
        if isScanning { reset() }
    }

    private func armTimeout(_ message: String) {
        timeout?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.reset(error: message) }
        timeout = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 30, execute: work)
    }

    private func resolve() {
        timeout?.cancel()
        timeout = nil
        let reply = pending
        pending = nil
        reply?(nil, nil)
    }

    func reset(error: String? = nil) {
        timeout?.cancel()
        timeout = nil
        manager?.delegate = nil
        peripheral?.delegate = nil
        if let manager, manager.state == .poweredOn {
            if manager.isScanning { manager.stopScan() }
            if let peripheral, peripheral.state != .disconnected {
                manager.cancelPeripheralConnection(peripheral)
            }
        }
        manager = nil
        peripheral = nil
        isScanning = false
        sensors.removeAll()
        let reply = pending
        pending = nil
        reply?(nil, error ?? "Pairing cancelled.")
        if streaming, error != nil {
            webView?.evaluateJavaScript("window.__pulseBle.lost()")
        }
        streaming = false
    }
}

extension HeartRateBridge: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central === manager else { return }
        switch central.state {
        case .poweredOn:
            if isScanning { central.scanForPeripherals(withServices: [heartRate]) }
        case .unknown, .resetting:
            if !isScanning { reset(error: "Bluetooth was interrupted.") }
        case .unauthorized:
            reset(error: "Allow Pulse to use Bluetooth in Settings.")
        case .poweredOff:
            reset(error: "Turn on Bluetooth and try again.")
        default:
            reset(error: "Bluetooth is unavailable on this device.")
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard central === manager, isScanning, !sensors.contains(where: { $0.id == peripheral.identifier }) else { return }
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name
        sensors.append(Sensor(peripheral: peripheral, name: name ?? "Heart rate sensor"))
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard central === manager, peripheral === self.peripheral else { return }
        peripheral.delegate = self
        peripheral.discoverServices([heartRate])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard central === manager, peripheral === self.peripheral else { return }
        reset(error: "Could not connect to the heart rate sensor.")
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard central === manager, peripheral === self.peripheral else { return }
        reset(error: "The heart rate sensor disconnected.")
    }
}

extension HeartRateBridge: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral === self.peripheral else { return }
        guard error == nil, let service = peripheral.services?.first(where: { $0.uuid == heartRate }) else {
            reset(error: "This device did not offer the heart rate service.")
            return
        }
        peripheral.discoverCharacteristics([measurement], for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard peripheral === self.peripheral, service.uuid == heartRate else { return }
        guard error == nil, let value = service.characteristics?.first(where: { $0.uuid == measurement }),
              value.properties.contains(.notify) else {
            reset(error: "This device cannot stream heart rate.")
            return
        }
        peripheral.setNotifyValue(true, for: value)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic,
                    error: Error?) {
        guard peripheral === self.peripheral, characteristic.uuid == measurement else { return }
        guard error == nil, characteristic.isNotifying else {
            reset(error: "Heart rate notifications are unavailable.")
            return
        }
        streaming = true
        resolve()
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === self.peripheral, characteristic.uuid == measurement, streaming,
              error == nil, let bytes = characteristic.value else { return }
        // Let the shared web parser handle sensor contact, 8/16-bit rates and short packets.
        webView?.callAsyncJavaScript("window.__pulseBle.value(bytes)", arguments: ["bytes": Array(bytes)],
                                     in: nil, in: .page, completionHandler: nil)
    }
}

extension HeartRateBridge {
    static let userScript = WKUserScript(source: """
        (() => {
          const post = type => window.webkit.messageHandlers.pulseBluetooth.postMessage(type);
          const characteristic = new EventTarget();
          characteristic.startNotifications = async () => characteristic;
          const device = new EventTarget();
          device.gatt = {
            connected: false,
            async connect() {
              await post('connect');
              this.connected = true;
              return this;
            },
            async getPrimaryService() {
              return { getCharacteristic: async () => characteristic };
            },
            disconnect() {
              this.connected = false;
              post('disconnect');
            }
          };
          window.__pulseBle = {
            value(bytes) {
              if (!device.gatt.connected) return;
              characteristic.value = new DataView(Uint8Array.from(bytes).buffer);
              characteristic.dispatchEvent(new Event('characteristicvaluechanged'));
            },
            lost() {
              device.gatt.connected = false;
              device.dispatchEvent(new Event('gattserverdisconnected'));
            }
          };
          navigator.bluetooth = {
            async requestDevice() {
              await post('scan');
              return device;
            }
          };
        })();
        """, injectionTime: .atDocumentStart, forMainFrameOnly: true)
}
