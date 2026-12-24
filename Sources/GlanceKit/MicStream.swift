import AVFoundation
import GlanceCore

/// A microphone as 16 kHz mono 16-bit PCM in ~100 ms chunks, plus a live level for the pill.
@MainActor
final class MicStream {
  enum Failure: Error { case noInput }

  /// Opens the microphone and returns what closes it. `onSound` gets PCM and its loudness on the audio thread; `onLost` says
  /// the microphone stopped by itself.
  typealias Open = @MainActor (_ onSound: @escaping @Sendable (Data, Float) -> Void,
                               _ onLost: @escaping @Sendable () -> Void) throws -> @MainActor () -> Void

  var onChunk: ((Data) -> Void)?
  let level = LevelMeter()
  private let open: Open
  private var close: (@MainActor () -> Void)?
  private var isOn = false
  /// Counts openings: what an earlier one still says is not for this one.
  private var opening = 0
  private var reopensLeft = 0
  private var pending = Data()
  /// Something listens: the pet makes no sound.
  private(set) static var isOpen = false

  static var permission: AVAuthorizationStatus { AVCaptureDevice.authorizationStatus(for: .audio) }
  static func requestPermission() async -> Bool { await AVCaptureDevice.requestAccess(for: .audio) }

  init(open: @escaping Open = MicStream.capture) { self.open = open }

  /// Opened anew for each hold, so it's the microphone in use now.
  func start() throws {
    stop()
    reopensLeft = 5
    try listen()
    isOn = true
    Self.isOpen = true
    PetSound.stop()
  }

  /// Stops capturing and returns the audio not yet handed out (under one chunk).
  @discardableResult
  func stop() -> Data {
    guard isOn else { return Data() }
    isOn = false
    close?()
    close = nil
    Self.isOpen = false
    level.value = 0
    let rest = pending
    pending = Data()
    return rest
  }

  private func listen() throws {
    opening += 1
    let mine = opening, level = self.level
    close = try open(
      { [weak self] data, loudness in
        level.value = loudness
        DispatchQueue.main.async { MainActor.assumeIsolated { self?.append(data, from: mine) } }
      },
      { [weak self] in DispatchQueue.main.async { MainActor.assumeIsolated { self?.lost(mine) } } })
  }

  /// It was unplugged, or failed: open the one in use now, keeping what was heard.
  private func lost(_ which: Int) {
    guard isOn, which == opening, reopensLeft > 0 else { return }
    reopensLeft -= 1
    close?()
    close = nil
    level.value = 0
    do { try listen() } catch {
      // Not ready yet.
      let next = opening
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in MainActor.assumeIsolated { self?.lost(next) } }
    }
  }

  private func append(_ data: Data, from which: Int) {
    guard isOn, which == opening else { return }
    pending.append(data)
    while pending.count >= PCM16Converter.chunkBytes {
      onChunk?(Data(pending.prefix(PCM16Converter.chunkBytes)))
      pending = Data(pending.dropFirst(PCM16Converter.chunkBytes))
    }
  }

  /// The microphone itself, not the Mac's default through AVAudioEngine: that stops when earbuds go into call mode, and puts them
  /// in it even to listen with another one.
  private static func capture(onSound: @escaping @Sendable (Data, Float) -> Void,
                              onLost: @escaping @Sendable () -> Void) throws -> @MainActor () -> Void {
    guard let mic = Microphone.inUse(), let device = AVCaptureDevice(uniqueID: mic.id) else { throw Failure.noInput }
    let session = AVCaptureSession(), output = AVCaptureAudioDataOutput(), ear = Ear(onSound)
    let input = try AVCaptureDeviceInput(device: device)
    guard session.canAddInput(input), session.canAddOutput(output) else { throw Failure.noInput }
    session.addInput(input)
    session.addOutput(output)
    output.audioSettings = PCM16Converter.format.settings
    output.setSampleBufferDelegate(ear, queue: DispatchQueue(label: "dev.glance.microphone"))
    let center = NotificationCenter.default
    let lost = [center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil) { _ in onLost() },
                center.addObserver(forName: AVCaptureDevice.wasDisconnectedNotification, object: device, queue: nil) { _ in onLost() }]
    let close: @MainActor () -> Void = {
      lost.forEach(center.removeObserver)
      // The output doesn't keep `ear`; this does, until here.
      withExtendedLifetime(ear) { session.stopRunning() }
    }
    session.startRunning()
    guard session.isRunning else {
      close()
      throw Failure.noInput
    }
    return close
  }
}

/// Takes the microphone's sound, on its queue.
private final class Ear: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
  private let onSound: @Sendable (Data, Float) -> Void
  /// The last 40 ms: a buffer can be 10 ms, too short to tell a voice from the gaps in it.
  private var recent: [Int16] = []

  init(_ onSound: @escaping @Sendable (Data, Float) -> Void) { self.onSound = onSound }

  func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection) {
    guard let data = try? buffer.dataBuffer?.dataBytes(), !data.isEmpty else { return }
    recent = (recent + data.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }).suffix(640)
    let sum = recent.reduce(Float(0)) { $0 + Float($1) * Float($1) }
    onSound(data, (sum / Float(recent.count)).squareRoot() / 32768)
  }
}
