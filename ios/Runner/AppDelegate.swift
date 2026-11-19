// xcode: set sdk=iOS

import AVFoundation
import Flutter
import ObjectiveC.runtime
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    AutexDiagnosticsLogger.shared.installNotificationObservers()
    AutexDiagnosticsLogger.shared.log("BOOT-1", "application:didFinishLaunchingWithOptions iniciado")
    StripeCardFormPostalCodeRemover.install()
    AutexCameraPresentationFixer.install()
    let ok = super.application(application, didFinishLaunchingWithOptions: launchOptions)
    if let controller = window?.rootViewController as? FlutterViewController {
      AutexNativeAudioRecorder.shared.registerMessenger(controller.binaryMessenger)
      AutexDiagnosticsLogger.shared.log(
        "BOOT-2",
        "Canal registrado via window.rootViewController (FlutterViewController)"
      )
    }
    return ok
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    AutexDiagnosticsLogger.shared.installNotificationObservers()
    AutexDiagnosticsLogger.shared.log("BOOT-3", "didInitializeImplicitFlutterEngine iniciado")
    StripeCardFormPostalCodeRemover.install()
    AutexCameraPresentationFixer.install()
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "AutexNativeAudioRecorder") {
      AutexNativeAudioRecorder.register(with: registrar)
      AutexDiagnosticsLogger.shared.log(
        "BOOT-4",
        "Canal com.autex/native_audio_recorder registrado via pluginRegistry.registrar"
      )
    } else {
      AutexNativeAudioRecorder.shared.registerMessenger(
        engineBridge.applicationRegistrar.messenger()
      )
      AutexDiagnosticsLogger.shared.log(
        "BOOT-4",
        "Canal com.autex/native_audio_recorder registrado via applicationRegistrar.messenger"
      )
    }
  }
}

// MARK: - Logger de Diagnóstico Ponto a Ponto (iOS)

final class AutexDiagnosticsLogger {
  static let shared = AutexDiagnosticsLogger()

  private var entries: [String] = []
  private let lock = NSLock()
  private var observersInstalled = false
  private let dateFormatter: DateFormatter = {
    let df = DateFormatter()
    df.dateFormat = "HH:mm:ss.SSS"
    return df
  }()

  func log(_ step: String, _ message: String) {
    let timestamp = dateFormatter.string(from: Date())
    let line = "[\(timestamp)] [\(step)] \(message)"
    NSLog("AUTEX_DIAG \(line)")
    lock.lock()
    entries.append(line)
    if entries.count > 400 {
      entries.removeFirst(entries.count - 400)
    }
    lock.unlock()
  }

  func getLogs() -> [String] {
    lock.lock()
    defer { lock.unlock() }
    return entries
  }

  func clear() {
    lock.lock()
    entries.removeAll()
    lock.unlock()
    log("CLEAR", "Logs de diagnóstico limpos pelo usuário.")
  }

  func installNotificationObservers() {
    guard !observersInstalled else { return }
    observersInstalled = true

    let nc = NotificationCenter.default

    nc.addObserver(
      forName: AVCaptureSession.didStartRunningNotification,
      object: nil,
      queue: .main
    ) { [weak self] note in
      let details = Self.describeCaptureSession(note.object as? AVCaptureSession)
      self?.log("CAP-NOTIF", "AVCaptureSessionDidStartRunning \(details)")
    }

    nc.addObserver(
      forName: AVCaptureSession.didStopRunningNotification,
      object: nil,
      queue: .main
    ) { [weak self] note in
      let details = Self.describeCaptureSession(note.object as? AVCaptureSession)
      self?.log("CAP-NOTIF", "AVCaptureSessionDidStopRunning \(details)")
    }

    nc.addObserver(
      forName: AVCaptureSession.wasInterruptedNotification,
      object: nil,
      queue: .main
    ) { [weak self] note in
      var reasonText = "desconhecido"
      if let raw = note.userInfo?[AVCaptureSessionInterruptionReasonKey] as? Int,
         let reason = AVCaptureSession.InterruptionReason(rawValue: raw)
      {
        reasonText = "\(Self.describeInterruptionReason(reason)) (raw=\(raw))"
      }
      let details = Self.describeCaptureSession(note.object as? AVCaptureSession)
      self?.log("CAP-ERROR", "AVCaptureSessionWasInterrupted reason=\(reasonText) \(details)")
    }

    nc.addObserver(
      forName: AVCaptureSession.interruptionEndedNotification,
      object: nil,
      queue: .main
    ) { [weak self] note in
      let details = Self.describeCaptureSession(note.object as? AVCaptureSession)
      self?.log("CAP-NOTIF", "AVCaptureSessionInterruptionEnded \(details)")
    }

    nc.addObserver(
      forName: AVCaptureSession.runtimeErrorNotification,
      object: nil,
      queue: .main
    ) { [weak self] note in
      let err = note.userInfo?[AVCaptureSessionErrorKey] as? NSError
      let errText = err.map { "\($0.domain) code=\($0.code) \($0.localizedDescription)" } ?? "nil"
      let details = Self.describeCaptureSession(note.object as? AVCaptureSession)
      self?.log("CAP-ERROR", "AVCaptureSessionRuntimeError error=\(errText) \(details)")
    }

    nc.addObserver(
      forName: AVAudioSession.interruptionNotification,
      object: nil,
      queue: .main
    ) { [weak self] note in
      let typeRaw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
      self?.log("AUD-NOTIF", "AVAudioSession.interruption typeRaw=\(String(describing: typeRaw))")
    }

    nc.addObserver(
      forName: AVAudioSession.routeChangeNotification,
      object: nil,
      queue: .main
    ) { [weak self] note in
      let reasonRaw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt ?? 0
      let session = AVAudioSession.sharedInstance()
      let inputs = session.currentRoute.inputs.map { "\($0.portType.rawValue):\($0.portName)" }
      let outputs = session.currentRoute.outputs.map { "\($0.portType.rawValue):\($0.portName)" }
      self?.log(
        "AUD-ROUTE",
        "RouteChange reason=\(reasonRaw) inputs=\(inputs) outputs=\(outputs) sr=\(session.sampleRate)"
      )
    }
  }

  private static func describeCaptureSession(_ session: AVCaptureSession?) -> String {
    guard let s = session else { return "(session=nil)" }
    let ptr = Unmanaged.passUnretained(s).toOpaque()
    return "[ptr=\(ptr) running=\(s.isRunning) interrupted=\(s.isInterrupted) inputs=\(s.inputs.count) outputs=\(s.outputs.count) autoAudio=\(s.automaticallyConfiguresApplicationAudioSession) usesAudio=\(s.usesApplicationAudioSession)]"
  }

  private static func describeInterruptionReason(_ reason: AVCaptureSession.InterruptionReason) -> String {
    switch reason {
    case .videoDeviceNotAvailableInBackground:
      return "videoDeviceNotAvailableInBackground"
    case .audioDeviceInUseByAnotherClient:
      return "audioDeviceInUseByAnotherClient"
    case .videoDeviceInUseByAnotherClient:
      return "videoDeviceInUseByAnotherClient"
    case .videoDeviceNotAvailableWithMultipleForegroundApps:
      return "videoDeviceNotAvailableWithMultipleForegroundApps"
    case .videoDeviceNotAvailableDueToSystemPressure:
      return "videoDeviceNotAvailableDueToSystemPressure"
    default:
      return "reason(rawValue=\(reason.rawValue))"
    }
  }
}

// MARK: - Gravador de Áudio Nativo + Ferramentas de Diagnóstico (com.autex/native_audio_recorder)

final class AutexNativeAudioRecorder: NSObject, FlutterPlugin, AVAudioRecorderDelegate {
  static let shared = AutexNativeAudioRecorder()
  private static let channelName = "com.autex/native_audio_recorder"

  /// Motores disponíveis para teste ponto a ponto:
  /// - `"aacRecorder"`: `AVAudioRecorder` com `kAudioFormatMPEG4AAC` (sem `AVEncoderBitRateKey`)
  /// - `"audioEngine"`: `AVAudioEngine` + `inputNode.installTap` gravando em `AVAudioFile`
  /// - `"wavRecorder"`: `AVAudioRecorder` com `kAudioFormatLinearPCM` (sem encoder AAC)
  var selectedEngineMode: String = "aacRecorder"

  /// Quando `true`, intercepta a abertura da câmera do `ImagePicker` e usa a
  /// `AutexDirectCameraViewController` (`AVCaptureSession` + `AVCaptureVideoPreviewLayer`).
  var useDirectCameraForImagePicker: Bool = false

  private var channels: [ObjectIdentifier: FlutterMethodChannel] = [:]
  private var audioRecorder: AVAudioRecorder?
  private var stoppingRecorder: AVAudioRecorder?
  private var recordingURL: URL?
  private var pendingStopCallback: ((Bool) -> Void)?
  private var pendingStopCancelHandler: (() -> Void)?
  private var meterTimer: Timer?
  private var meterTickCount: Int = 0
  private var maxPeakPowerSeen: Float = -160.0
  private var saveBackupCopyForCurrentRecording = false

  // Estado do modo AVAudioEngine
  private let engineStateLock = NSLock()
  private var audioEngine: AVAudioEngine?
  private var engineAudioFile: AVAudioFile?
  private var isEngineRecording: Bool = false
  private var engineBuffersWritten: Int = 0
  private var engineFramesWritten: Int64 = 0
  private var engineLastRmsDb: Float = -160.0

  // Players de teste local/remoto do painel de diagnóstico
  private var localTestPlayer: AVAudioPlayer?
  private var remoteTestPlayer: AVPlayer?
  private var remoteItemObserver: NSKeyValueObservation?

  private var lastBackupRecordingURL: URL {
    URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("autex_last_recorded.m4a")
  }

  static func register(with registrar: FlutterPluginRegistrar) {
    shared.registerMessenger(registrar.messenger())
  }

  func registerMessenger(_ messenger: FlutterBinaryMessenger) {
    let key = ObjectIdentifier(messenger as AnyObject)
    guard channels[key] == nil else { return }
    let channel = FlutterMethodChannel(
      name: Self.channelName,
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }
    channels[key] = channel
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "hasPermission":
      checkOrRequestPermission { granted in
        AutexDiagnosticsLogger.shared.log("AUDIO-PERM", "hasPermission -> \(granted)")
        result(granted)
      }

    case "isRecording":
      engineStateLock.lock()
      let engineActive = isEngineRecording
      engineStateLock.unlock()
      let active = (audioRecorder?.isRecording ?? false) || engineActive
      result(active)

    case "start":
      guard let args = call.arguments as? [String: Any],
            let path = args["path"] as? String,
            !path.isEmpty
      else {
        AutexDiagnosticsLogger.shared.log("AUDIO-ERR", "start chamado sem path válido")
        result(
          FlutterError(
            code: "invalid_args",
            message: "Caminho do arquivo de áudio não informado.",
            details: nil
          )
        )
        return
      }
      let modeOverride = args["engineMode"] as? String
      let saveDiagnosticCopy = args["saveDiagnosticCopy"] as? Bool ?? false
      startRecording(
        atPath: path,
        engineMode: modeOverride ?? selectedEngineMode,
        saveDiagnosticCopy: saveDiagnosticCopy,
        result: result
      )

    case "stop":
      stopRecording(result: result)

    case "cancel":
      AutexDiagnosticsLogger.shared.log("AUDIO-CANCEL", "cancel() chamado")
      cancelActiveRecordingIfNeeded()
      result(nil)

    case "activatePlaybackSession":
      activatePlaybackSession()
      result(true)

    case "getLogs":
      result(AutexDiagnosticsLogger.shared.getLogs())

    case "clearLogs":
      AutexDiagnosticsLogger.shared.clear()
      result(true)

    case "getConfig":
      result([
        "engineMode": selectedEngineMode,
        "useDirectCamera": useDirectCameraForImagePicker,
      ])

    case "setConfig":
      if let args = call.arguments as? [String: Any] {
        if let mode = args["engineMode"] as? String {
          selectedEngineMode = mode
          AutexDiagnosticsLogger.shared.log("CFG", "Motor de áudio alterado para: \(mode)")
        }
        if let directCam = args["useDirectCamera"] as? Bool {
          useDirectCameraForImagePicker = directCam
          AutexDiagnosticsLogger.shared.log(
            "CFG",
            "Modo câmera direta alterado para: \(directCam)"
          )
        }
      }
      result([
        "engineMode": selectedEngineMode,
        "useDirectCamera": useDirectCameraForImagePicker,
      ])

    case "inspectAudioSession":
      let info = inspectAudioSession()
      result(info)

    case "inspectCameraSystem":
      let info = AutexCameraPresentationFixer.inspectCameraSystem()
      result(info)

    case "playLastLocalRecording":
      playLastLocalRecording(result: result)

    case "testRemoteAudioUrl":
      guard let args = call.arguments as? [String: Any],
            let urlStr = args["url"] as? String,
            !urlStr.isEmpty
      else {
        result("URL vazia")
        return
      }
      testRemoteAudioUrl(urlStr, result: result)

    case "openDirectNativeCamera":
      AutexCameraPresentationFixer.presentDirectCameraStandalone(result: result)

    default:
      result(FlutterMethodNotImplemented)
    }
  }

  func inspectAudioSession() -> String {
    let s = AVAudioSession.sharedInstance()
    let perm: String
    switch s.recordPermission {
    case .granted: perm = "granted"
    case .denied: perm = "denied"
    case .undetermined: perm = "undetermined"
    @unknown default: perm = "unknown"
    }
    let availInputs = (s.availableInputs ?? []).map {
      "\($0.portType.rawValue)(\($0.portName), uid=\($0.uid), dataSources=\($0.dataSources?.count ?? 0))"
    }
    let routeIn = s.currentRoute.inputs.map {
      "\($0.portType.rawValue)(\($0.portName), ch=\($0.channels?.count ?? 0))"
    }
    let routeOut = s.currentRoute.outputs.map {
      "\($0.portType.rawValue)(\($0.portName))"
    }
    let summary =
      "perm=\(perm) | category=\(s.category.rawValue) | mode=\(s.mode.rawValue) | options=\(s.categoryOptions.rawValue) | sampleRate=\(s.sampleRate) | inputChannels=\(s.inputNumberOfChannels)/max=\(s.maximumInputNumberOfChannels) | isInputAvailable=\(s.isInputAvailable) | otherAudio=\(s.isOtherAudioPlaying) | routeIn=\(routeIn) | routeOut=\(routeOut) | availInputs=\(availInputs)"
    AutexDiagnosticsLogger.shared.log("AUDIO-INSPECT", summary)
    return summary
  }

  private func activatePlaybackSession() {
    let s = AVAudioSession.sharedInstance()
    do {
      try s.setCategory(.playback, mode: .default, options: [])
      try s.setActive(true)
      AutexDiagnosticsLogger.shared.log(
        "PLAY-SESSION",
        "AVAudioSession ativada para .playback (routeOut=\(s.currentRoute.outputs.map { $0.portType.rawValue }))"
      )
    } catch {
      AutexDiagnosticsLogger.shared.log(
        "PLAY-SESSION-ERR",
        "Falha ao ativar sessão .playback: \(error.localizedDescription)"
      )
    }
  }

  private func checkOrRequestPermission(completion: @escaping (Bool) -> Void) {
    let session = AVAudioSession.sharedInstance()
    switch session.recordPermission {
    case .granted:
      completion(true)
    case .denied:
      completion(false)
    case .undetermined:
      AutexDiagnosticsLogger.shared.log("AUDIO-1", "Solicitando permissão de microfone ao iOS...")
      session.requestRecordPermission { granted in
        DispatchQueue.main.async {
          completion(granted)
        }
      }
    @unknown default:
      session.requestRecordPermission { granted in
        DispatchQueue.main.async {
          completion(granted)
        }
      }
    }
  }

  private func startRecording(
    atPath path: String,
    engineMode: String,
    saveDiagnosticCopy: Bool,
    result: @escaping FlutterResult
  ) {
    AutexDiagnosticsLogger.shared.log(
      "AUDIO-1",
      "Iniciando startRecording mode=\(engineMode) path=\(path)"
    )
    checkOrRequestPermission { [weak self] granted in
      guard let self = self else { return }
      guard granted else {
        AutexDiagnosticsLogger.shared.log("AUDIO-ERR", "Permissão de microfone NEGADA pelo iOS")
        result(
          FlutterError(
            code: "permission_denied",
            message: "Permissão de microfone negada.",
            details: nil
          )
        )
        return
      }

      self.cancelActiveRecordingIfNeeded()
      self.saveBackupCopyForCurrentRecording = saveDiagnosticCopy
      _ = self.inspectAudioSession()

      let session = AVAudioSession.sharedInstance()
      do {
        if #available(iOS 14.5, *) {
          try? session.setPrefersNoInterruptionsFromSystemAlerts(false)
        }
        if #available(iOS 13.0, *) {
          try? session.setAllowHapticsAndSystemSoundsDuringRecording(false)
        }
        #if compiler(>=6.2)
          let categoryOptions: AVAudioSession.CategoryOptions = [
            .defaultToSpeaker,
            .allowBluetoothHFP,
          ]
        #else
          let categoryOptions: AVAudioSession.CategoryOptions = [
            .defaultToSpeaker,
            .allowBluetooth,
          ]
        #endif
        try session.setCategory(
          .playAndRecord,
          mode: .default,
          options: categoryOptions
        )
        try session.setActive(true)
        AutexDiagnosticsLogger.shared.log(
          "AUDIO-2",
          "Sessão .playAndRecord ativa! sr=\(session.sampleRate) inCh=\(session.inputNumberOfChannels) routeIn=\(session.currentRoute.inputs.map { $0.portType.rawValue })"
        )
      } catch {
        AutexDiagnosticsLogger.shared.log(
          "AUDIO-ERR",
          "Falha ao ativar AVAudioSession: \(error.localizedDescription)"
        )
        result(
          FlutterError(
            code: "audio_session_error",
            message: "Não foi possível ativar a sessão de áudio: \(error.localizedDescription)",
            details: nil
          )
        )
        return
      }

      guard session.isInputAvailable else {
        AutexDiagnosticsLogger.shared.log("AUDIO-ERR", "session.isInputAvailable == false")
        self.deactivateAudioSession()
        result(
          FlutterError(
            code: "no_input",
            message: "Nenhum microfone disponível no dispositivo.",
            details: nil
          )
        )
        return
      }

      // Se a rota atual não tiver input selecionado mas houver inputs disponíveis
      if session.currentRoute.inputs.isEmpty,
         let builtInMic = session.availableInputs?.first(where: { $0.portType == .builtInMic })
           ?? session.availableInputs?.first
      {
        try? session.setPreferredInput(builtInMic)
        AutexDiagnosticsLogger.shared.log(
          "AUDIO-2B",
          "Forçado preferredInput para \(builtInMic.portName)"
        )
      }

      let fileURL = path.hasPrefix("file://")
        ? (URL(string: path) ?? URL(fileURLWithPath: path))
        : URL(fileURLWithPath: path)

      let dirURL = fileURL.deletingLastPathComponent()
      try? FileManager.default.createDirectory(
        at: dirURL,
        withIntermediateDirectories: true
      )

      if engineMode == "audioEngine" {
        self.startWithAVAudioEngine(fileURL: fileURL, session: session, result: result)
        return
      }

      let hwSampleRate = session.sampleRate > 0 ? session.sampleRate : 44100.0
      var candidateSettings: [(name: String, dict: [String: Any])] = []

      if engineMode == "wavRecorder" {
        candidateSettings.append((
          name: "LinearPCM-16bit-\(Int(hwSampleRate))Hz",
          dict: [
            AVFormatIDKey: Int(kAudioFormatLinearPCM),
            AVSampleRateKey: hwSampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsFloatKey: false,
          ]
        ))
      }

      candidateSettings.append(contentsOf: [
        (
          name: "AAC-High-\(Int(hwSampleRate))Hz",
          dict: [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: hwSampleRate,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
          ]
        ),
        (
          name: "AAC-High-44100Hz",
          dict: [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 44100.0,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
          ]
        ),
        (
          name: "AAC-Minimal-48000Hz",
          dict: [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 48000.0,
            AVNumberOfChannelsKey: 1,
          ]
        ),
        (
          name: "AppleLossless-\(Int(hwSampleRate))Hz",
          dict: [
            AVFormatIDKey: Int(kAudioFormatAppleLossless),
            AVSampleRateKey: hwSampleRate,
            AVNumberOfChannelsKey: 1,
          ]
        ),
      ])

      for candidate in candidateSettings {
        try? FileManager.default.removeItem(at: fileURL)
        do {
          let recorder = try AVAudioRecorder(url: fileURL, settings: candidate.dict)
          recorder.delegate = self
          recorder.isMeteringEnabled = true

          let prepOk = recorder.prepareToRecord()
          let recOk = prepOk ? recorder.record() : false
          let isRec = recorder.isRecording
          AutexDiagnosticsLogger.shared.log(
            "AUDIO-3",
            "Candidato \(candidate.name): init=OK prepareToRecord=\(prepOk) record()=\(recOk) isRecording=\(isRec)"
          )

          if prepOk && recOk && isRec {
            self.audioRecorder = recorder
            self.recordingURL = fileURL
            self.startMeterTimer()
            result(nil)
            return
          }
          recorder.stop()
        } catch {
          AutexDiagnosticsLogger.shared.log(
            "AUDIO-3-ERR",
            "Candidato \(candidate.name) lançou erro: \(error.localizedDescription)"
          )
        }
      }

      // Se todos os candidatos do AVAudioRecorder falharem, faz fallback automático para AVAudioEngine!
      AutexDiagnosticsLogger.shared.log(
        "AUDIO-3-FALLBACK",
        "AVAudioRecorder falhou em todos os candidatos; iniciando fallback com AVAudioEngine..."
      )
      self.startWithAVAudioEngine(fileURL: fileURL, session: session, result: result)
    }
  }

  private func startWithAVAudioEngine(
    fileURL: URL,
    session: AVAudioSession,
    result: @escaping FlutterResult
  ) {
    try? FileManager.default.removeItem(at: fileURL)
    let engine = AVAudioEngine()
    let inputNode = engine.inputNode
    let inputFormat = inputNode.outputFormat(forBus: 0)

    AutexDiagnosticsLogger.shared.log(
      "ENGINE-1",
      "inputNode format: sr=\(inputFormat.sampleRate) ch=\(inputFormat.channelCount) commonFormat=\(inputFormat.commonFormat.rawValue)"
    )

    guard inputFormat.sampleRate > 0 && inputFormat.channelCount > 0 else {
      AutexDiagnosticsLogger.shared.log("ENGINE-ERR", "inputFormat inválido (sr=0 ou ch=0)")
      deactivateAudioSession()
      result(
        FlutterError(
          code: "invalid_input_format",
          message: "Formato de entrada do microfone inválido.",
          details: nil
        )
      )
      return
    }

    let settings: [String: Any] = [
      AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
      AVSampleRateKey: inputFormat.sampleRate,
      AVNumberOfChannelsKey: Int(inputFormat.channelCount),
      AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
    ]

    let audioFile: AVAudioFile
    do {
      audioFile = try AVAudioFile(
        forWriting: fileURL,
        settings: settings,
        commonFormat: inputFormat.commonFormat,
        interleaved: inputFormat.isInterleaved
      )
    } catch {
      AutexDiagnosticsLogger.shared.log(
        "ENGINE-ERR",
        "Falha ao criar AVAudioFile: \(error.localizedDescription)"
      )
      deactivateAudioSession()
      result(
        FlutterError(
          code: "audio_file_create_failed",
          message: "Falha ao criar arquivo de áudio: \(error.localizedDescription)",
          details: nil
        )
      )
      return
    }

    engineStateLock.lock()
    engineBuffersWritten = 0
    engineFramesWritten = 0
    engineLastRmsDb = -160.0
    maxPeakPowerSeen = -160.0
    engineAudioFile = audioFile
    isEngineRecording = true
    engineStateLock.unlock()
    recordingURL = fileURL

    inputNode.removeTap(onBus: 0)
    inputNode.installTap(onBus: 0, bufferSize: 4096, format: inputFormat) {
      [weak self] buffer, _ in
      guard let self = self else { return }
      self.engineStateLock.lock()
      let active = self.isEngineRecording
      let file = self.engineAudioFile
      self.engineStateLock.unlock()
      guard active, let file = file else {
        return
      }
      do {
        try file.write(from: buffer)

        var db: Float?
        if let channelData = buffer.floatChannelData?[0], buffer.frameLength > 0 {
          let count = Int(buffer.frameLength)
          var sumSquares: Float = 0
          for i in 0..<count {
            let sample = channelData[i]
            sumSquares += sample * sample
          }
          let rms = sqrt(sumSquares / Float(count))
          db = rms > 0.000001 ? (20.0 * log10(rms)) : -160.0
        }

        self.engineStateLock.lock()
        self.engineBuffersWritten += 1
        self.engineFramesWritten += Int64(buffer.frameLength)
        if let db = db {
          self.engineLastRmsDb = db
          if db > self.maxPeakPowerSeen {
            self.maxPeakPowerSeen = db
          }
        }
        self.engineStateLock.unlock()
      } catch {
        AutexDiagnosticsLogger.shared.log(
          "ENGINE-WRITE-ERR",
          "Erro ao gravar buffer: \(error.localizedDescription)"
        )
      }
    }

    do {
      engine.prepare()
      try engine.start()
      audioEngine = engine
      AutexDiagnosticsLogger.shared.log(
        "ENGINE-2",
        "AVAudioEngine iniciado com sucesso! isRunning=\(engine.isRunning)"
      )
      startMeterTimer()
      result(nil)
    } catch {
      engineStateLock.lock()
      isEngineRecording = false
      engineAudioFile = nil
      engineStateLock.unlock()
      inputNode.removeTap(onBus: 0)
      AutexDiagnosticsLogger.shared.log(
        "ENGINE-ERR",
        "Falha ao iniciar AVAudioEngine: \(error.localizedDescription)"
      )
      deactivateAudioSession()
      result(
        FlutterError(
          code: "engine_start_failed",
          message: "Não foi possível iniciar o motor de áudio: \(error.localizedDescription)",
          details: nil
        )
      )
    }
  }

  private func startMeterTimer() {
    meterTimer?.invalidate()
    meterTickCount = 0
    engineStateLock.lock()
    maxPeakPowerSeen = -160.0
    engineStateLock.unlock()
    meterTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
      guard let self = self else { return }
      self.meterTickCount += 1
      let size =
        self.recordingURL.flatMap {
          try? FileManager.default.attributesOfItem(atPath: $0.path)[.size] as? Int
        } ?? 0

      if let rec = self.audioRecorder {
        rec.updateMeters()
        let avg = rec.averagePower(forChannel: 0)
        let peak = rec.peakPower(forChannel: 0)
        self.engineStateLock.lock()
        if peak > self.maxPeakPowerSeen {
          self.maxPeakPowerSeen = peak
        }
        let maxSeen = self.maxPeakPowerSeen
        self.engineStateLock.unlock()
        let t = String(format: "%.1fs", rec.currentTime)
        let avgStr = String(format: "%.1fdB", avg)
        let peakStr = String(format: "%.1fdB", peak)
        AutexDiagnosticsLogger.shared.log(
          "AUDIO-4-METER",
          "t=\(t) isRec=\(rec.isRecording) avg=\(avgStr) peak=\(peakStr) maxPeak=\(String(format: "%.1fdB", maxSeen)) size=\(size)B"
        )
      } else {
        self.engineStateLock.lock()
        let engineActive = self.isEngineRecording
        let buffers = self.engineBuffersWritten
        let frames = self.engineFramesWritten
        let lastRms = self.engineLastRmsDb
        let maxSeen = self.maxPeakPowerSeen
        self.engineStateLock.unlock()
        if engineActive {
          let rmsStr = String(format: "%.1fdB", lastRms)
          AutexDiagnosticsLogger.shared.log(
            "ENGINE-3-METER",
            "buffers=\(buffers) frames=\(frames) rms=\(rmsStr) maxRms=\(String(format: "%.1fdB", maxSeen)) size=\(size)B"
          )
        }
      }
    }
  }

  private func stopMeterTimer() {
    meterTimer?.invalidate()
    meterTimer = nil
  }

  private func stopRecording(result: @escaping FlutterResult) {
    stopMeterTimer()

    engineStateLock.lock()
    let engineActive = isEngineRecording
    let buffers = engineBuffersWritten
    let frames = engineFramesWritten
    engineStateLock.unlock()

    if engineActive, let engine = audioEngine, let url = recordingURL {
      AutexDiagnosticsLogger.shared.log(
        "ENGINE-4-STOP",
        "Parando AVAudioEngine: buffers=\(buffers) frames=\(frames)"
      )
      engineStateLock.lock()
      isEngineRecording = false
      engineStateLock.unlock()
      engine.inputNode.removeTap(onBus: 0)
      engine.stop()
      audioEngine = nil
      engineStateLock.lock()
      engineAudioFile = nil // Fecha o AVAudioFile e faz flush do cabeçalho .m4a
      engineStateLock.unlock()
      recordingURL = nil
      deactivateAudioSession()
      inspectAndCompleteRecordedFile(at: url, result: result)
      return
    }

    guard let recorder = audioRecorder, let url = recordingURL else {
      AutexDiagnosticsLogger.shared.log(
        "AUDIO-STOP-WARN",
        "stopRecording chamado mas audioRecorder/recordingURL era nil"
      )
      deactivateAudioSession()
      result(nil)
      return
    }

    AutexDiagnosticsLogger.shared.log(
      "AUDIO-5-STOP",
      "Parando AVAudioRecorder: currentTime=\(String(format: "%.2fs", recorder.currentTime)) isRecording=\(recorder.isRecording) maxPeak=\(String(format: "%.1fdB", maxPeakPowerSeen))"
    )

    audioRecorder = nil
    recordingURL = nil
    stoppingRecorder = recorder

    var completed = false
    let finish: (Bool) -> Void = { [weak self] flag in
      guard !completed else { return }
      completed = true
      self?.pendingStopCallback = nil
      self?.pendingStopCancelHandler = nil
      self?.stoppingRecorder = nil
      self?.deactivateAudioSession()
      AutexDiagnosticsLogger.shared.log(
        "AUDIO-6-FINISH",
        "Finalização do AVAudioRecorder concluída (delegateFlag=\(flag))"
      )
      self?.inspectAndCompleteRecordedFile(at: url, result: result)
    }

    pendingStopCallback = finish
    pendingStopCancelHandler = {
      guard !completed else { return }
      completed = true
      result(nil)
    }

    if recorder.isRecording {
      recorder.stop()
      DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
        if !completed {
          AutexDiagnosticsLogger.shared.log(
            "AUDIO-6-TIMEOUT",
            "Timeout de 1.0s aguardando audioRecorderDidFinishRecording; prosseguindo..."
          )
          finish(true)
        }
      }
    } else {
      finish(true)
    }
  }

  private func inspectAndCompleteRecordedFile(at url: URL, result: @escaping FlutterResult) {
    let exists = FileManager.default.fileExists(atPath: url.path)
    let fileSize =
      (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0

    var headerHex = ""
    if let data = try? Data(contentsOf: url, options: .mappedIfSafe) {
      let prefix = data.prefix(24)
      headerHex = prefix.map { String(format: "%02x", $0) }.joined(separator: " ")
    }

    let asset = AVURLAsset(url: url)
    let assetDurationSec = CMTimeGetSeconds(asset.duration)
    let playerDurationSec = (try? AVAudioPlayer(contentsOf: url))?.duration ?? -1.0

    AutexDiagnosticsLogger.shared.log(
      "AUDIO-7-FILE",
      "Arquivo gravado: exists=\(exists) size=\(fileSize)B assetDuration=\(String(format: "%.2fs", assetDurationSec)) audioPlayerDuration=\(String(format: "%.2fs", playerDurationSec)) maxPeak=\(String(format: "%.1fdB", maxPeakPowerSeen)) header=[\(headerHex)]"
    )

    let shouldSaveBackup = saveBackupCopyForCurrentRecording
    saveBackupCopyForCurrentRecording = false
    if shouldSaveBackup && fileSize > 256 {
      try? FileManager.default.removeItem(at: lastBackupRecordingURL)
      try? FileManager.default.copyItem(at: url, to: lastBackupRecordingURL)
      AutexDiagnosticsLogger.shared.log(
        "AUDIO-7-BACKUP",
        "Cópia de diagnóstico salva em \(lastBackupRecordingURL.lastPathComponent)"
      )
    }

    if fileSize <= 256 {
      try? FileManager.default.removeItem(at: url)
      result(
        FlutterError(
          code: "empty_recording",
          message: "Gravação vazia (size=\(fileSize)B).",
          details: "fileSize=\(fileSize)"
        )
      )
      return
    }

    result(url.path)
  }

  private func playLastLocalRecording(result: @escaping FlutterResult) {
    let url = lastBackupRecordingURL
    guard FileManager.default.fileExists(atPath: url.path) else {
      let msg = "Nenhuma gravação local encontrada em \(url.lastPathComponent). Grave um áudio primeiro."
      AutexDiagnosticsLogger.shared.log("LOCAL-PLAY-ERR", msg)
      result(msg)
      return
    }

    let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
    activatePlaybackSession()

    do {
      let player = try AVAudioPlayer(contentsOf: url)
      player.volume = 1.0
      let prep = player.prepareToPlay()
      let played = player.play()
      localTestPlayer = player
      let msg =
        "Reproduzindo arquivo local: size=\(size)B duration=\(String(format: "%.2fs", player.duration)) channels=\(player.numberOfChannels) prepare=\(prep) play=\(played)"
      AutexDiagnosticsLogger.shared.log("LOCAL-PLAY-OK", msg)
      result(msg)
    } catch {
      let msg = "Erro no AVAudioPlayer local: \(error.localizedDescription) (size=\(size)B)"
      AutexDiagnosticsLogger.shared.log("LOCAL-PLAY-ERR", msg)
      result(msg)
    }
  }

  private func testRemoteAudioUrl(_ urlStr: String, result: @escaping FlutterResult) {
    let safeUrl = urlStr.split(separator: "?").first.map(String.init) ?? urlStr
    AutexDiagnosticsLogger.shared.log("REMOTE-TEST-1", "Testando URL remota no AVPlayer: \(safeUrl)")
    guard let url = URL(string: urlStr) else {
      let msg = "URL inválida: \(urlStr)"
      AutexDiagnosticsLogger.shared.log("REMOTE-TEST-ERR", msg)
      result(msg)
      return
    }

    activatePlaybackSession()
    remoteItemObserver?.invalidate()
    remoteTestPlayer?.pause()

    let asset = AVURLAsset(url: url)
    let item = AVPlayerItem(asset: asset)
    let player = AVPlayer(playerItem: item)
    player.volume = 1.0
    remoteTestPlayer = player

    let stateLock = NSLock()
    var finished = false
    let completeOnce: (String) -> Void = { [weak self] msg in
      stateLock.lock()
      if finished {
        stateLock.unlock()
        return
      }
      finished = true
      stateLock.unlock()
      DispatchQueue.main.async {
        self?.remoteItemObserver?.invalidate()
        self?.remoteItemObserver = nil
        result(msg)
      }
    }

    remoteItemObserver = item.observe(\.status, options: [.initial, .new]) {
      observedItem, _ in
      switch observedItem.status {
      case .readyToPlay:
        let dur = CMTimeGetSeconds(observedItem.duration)
        player.play()
        let msg =
          "AVPlayerItem.readyToPlay! duration=\(String(format: "%.2fs", dur)) tracks=\(observedItem.tracks.count)"
        AutexDiagnosticsLogger.shared.log("REMOTE-TEST-OK", msg)
        completeOnce(msg)
      case .failed:
        let err = observedItem.error as NSError?
        let msg =
          "AVPlayerItem.failed! domain=\(err?.domain ?? "?") code=\(err?.code ?? -1) desc=\(err?.localizedDescription ?? "sem erro")"
        AutexDiagnosticsLogger.shared.log("REMOTE-TEST-FAIL", msg)
        completeOnce(msg)
      case .unknown:
        AutexDiagnosticsLogger.shared.log("REMOTE-TEST-WAIT", "AVPlayerItem.status == .unknown")
      @unknown default:
        break
      }
    }

    DispatchQueue.main.asyncAfter(deadline: .now() + 6.0) {
      stateLock.lock()
      let alreadyFinished = finished
      stateLock.unlock()
      guard !alreadyFinished else { return }
      let msg = "Timeout (6s) aguardando AVPlayerItem carregar a URL remota."
      AutexDiagnosticsLogger.shared.log("REMOTE-TEST-TIMEOUT", msg)
      completeOnce(msg)
    }
  }

  func cancelActiveRecordingIfNeeded() {
    stopMeterTimer()
    let cancelPendingStop = pendingStopCancelHandler
    pendingStopCallback = nil
    pendingStopCancelHandler = nil
    saveBackupCopyForCurrentRecording = false
    cancelPendingStop?()

    engineStateLock.lock()
    let hasEngine = isEngineRecording || audioEngine != nil
    isEngineRecording = false
    engineStateLock.unlock()

    if hasEngine {
      audioEngine?.inputNode.removeTap(onBus: 0)
      audioEngine?.stop()
      audioEngine = nil
      engineStateLock.lock()
      engineAudioFile = nil
      engineStateLock.unlock()
    }

    if let recorder = audioRecorder {
      recorder.delegate = nil
      if recorder.isRecording {
        recorder.stop()
      }
      recorder.deleteRecording()
    }
    if let stopping = stoppingRecorder {
      stopping.delegate = nil
      if stopping.isRecording {
        stopping.stop()
      }
    }
    if let url = recordingURL {
      try? FileManager.default.removeItem(at: url)
    }
    audioRecorder = nil
    stoppingRecorder = nil
    recordingURL = nil
    deactivateAudioSession()
  }

  private func deactivateAudioSession() {
    let session = AVAudioSession.sharedInstance()
    if #available(iOS 14.5, *) {
      try? session.setPrefersNoInterruptionsFromSystemAlerts(false)
    }
    if #available(iOS 13.0, *) {
      try? session.setAllowHapticsAndSystemSoundsDuringRecording(false)
    }
    try? session.setPreferredInput(nil)
    try? session.setCategory(.playback, mode: .default, options: [])
    try? session.setActive(false, options: .notifyOthersOnDeactivation)
  }

  func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
    AutexDiagnosticsLogger.shared.log(
      "AUDIO-DELEGATE",
      "audioRecorderDidFinishRecording disparou: successfully=\(flag)"
    )
    DispatchQueue.main.async { [weak self] in
      self?.pendingStopCallback?(flag)
    }
  }

  func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: Error?) {
    AutexDiagnosticsLogger.shared.log(
      "AUDIO-DELEGATE-ERR",
      "audioRecorderEncodeErrorDidOccur: \(error?.localizedDescription ?? "nil")"
    )
    DispatchQueue.main.async { [weak self] in
      self?.pendingStopCallback?(false)
    }
  }
}

// MARK: - Correção e Diagnóstico Ponto a Ponto da Câmera no iPhone

private enum AutexCameraPresentationFixer {
  private static var installed = false

  static func install() {
    guard !installed else { return }
    installed = true

    swizzleFLTImagePickerPlugin()
    swizzleViewControllerPresent()
  }

  static func prepareAudioSessionForCamera() {
    AutexNativeAudioRecorder.shared.cancelActiveRecordingIfNeeded()
    let session = AVAudioSession.sharedInstance()
    if #available(iOS 14.5, *) {
      try? session.setPrefersNoInterruptionsFromSystemAlerts(false)
    }
    if #available(iOS 13.0, *) {
      try? session.setAllowHapticsAndSystemSoundsDuringRecording(false)
    }
    try? session.setPreferredInput(nil)
    try? session.setCategory(.ambient)
    try? session.setActive(false, options: .notifyOthersOnDeactivation)
    AutexDiagnosticsLogger.shared.log(
      "CAM-AUDIO",
      "AVAudioSession limpa e desativada (.ambient) antes da câmera"
    )
  }

  static func inspectCameraSystem() -> String {
    let authStatus = AVCaptureDevice.authorizationStatus(for: .video)
    let authStr: String
    switch authStatus {
    case .authorized: authStr = "authorized"
    case .denied: authStr = "denied"
    case .restricted: authStr = "restricted"
    case .notDetermined: authStr = "notDetermined"
    @unknown default: authStr = "unknown"
    }

    let discovery = AVCaptureDevice.DiscoverySession(
      deviceTypes: [.builtInWideAngleCamera, .builtInUltraWideCamera, .builtInTelephotoCamera],
      mediaType: .video,
      position: .unspecified
    )
    let devices = discovery.devices.map {
      "\($0.localizedName)(pos=\($0.position.rawValue), connected=\($0.isConnected), suspended=\($0.isSuspended))"
    }

    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    var windowsDesc: [String] = []
    for scene in scenes {
      for (idx, win) in scene.windows.enumerated() {
        let rootName = win.rootViewController.map { String(describing: type(of: $0)) } ?? "nil"
        let presName =
          win.rootViewController?.presentedViewController.map { String(describing: type(of: $0)) }
          ?? "nil"
        windowsDesc.append(
          "w[\(idx)]:level=\(win.windowLevel.rawValue),key=\(win.isKeyWindow),hidden=\(win.isHidden),root=\(rootName),presented=\(presName)"
        )
      }
    }

    let summary =
      "videoAuth=\(authStr) | sourceCameraAvail=\(UIImagePickerController.isSourceTypeAvailable(.camera)) | devices=\(devices) | windows=\(windowsDesc)"
    AutexDiagnosticsLogger.shared.log("CAM-INSPECT", summary)
    return summary
  }

  static func topMostMainViewController() -> UIViewController? {
    let scenes = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .filter {
        $0.activationState == .foregroundActive || $0.activationState == .foregroundInactive
      }

    var mainWindow: UIWindow?
    for scene in scenes {
      if let win = scene.windows.first(where: {
        $0.windowLevel == .normal && !$0.isHidden && $0.rootViewController != nil && $0.isKeyWindow
      }) {
        mainWindow = win
        break
      }
      if let win = scene.windows.first(where: {
        $0.windowLevel == .normal && !$0.isHidden && $0.rootViewController != nil
      }) {
        mainWindow = win
        break
      }
    }

    if mainWindow == nil {
      for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
        if let win = scene.windows.first(where: {
          $0.windowLevel == .normal && !$0.isHidden && $0.rootViewController != nil
        }) {
          mainWindow = win
          break
        }
      }
    }

    if let win = mainWindow, !win.isKeyWindow {
      win.makeKey()
    }

    guard let root = mainWindow?.rootViewController else {
      return nil
    }
    return topPresentedController(from: root)
  }

  static func topPresentedController(from root: UIViewController) -> UIViewController {
    var current = root
    while let presented = current.presentedViewController, !presented.isBeingDismissed {
      current = presented
    }
    return current
  }

  static func presentDirectCameraStandalone(result: @escaping FlutterResult) {
    prepareAudioSessionForCamera()
    _ = inspectCameraSystem()

    guard let presenter = topMostMainViewController() else {
      AutexDiagnosticsLogger.shared.log(
        "DIRECT-CAM-ERR",
        "Não foi possível localizar topMostMainViewController()"
      )
      result(
        FlutterError(
          code: "no_presenter",
          message: "ViewController principal não encontrado.",
          details: nil
        )
      )
      return
    }

    let directVC = AutexDirectCameraViewController { capturedImage in
      guard let image = capturedImage,
            let jpegData = image.jpegData(compressionQuality: 0.88)
      else {
        AutexDiagnosticsLogger.shared.log("DIRECT-CAM", "Captura cancelada pelo usuário")
        result(nil)
        return
      }
      let fileURL = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("autex_cam_\(UUID().uuidString).jpg")
      do {
        try jpegData.write(to: fileURL, options: .atomic)
        AutexDiagnosticsLogger.shared.log(
          "DIRECT-CAM-OK",
          "Foto capturada com sucesso: \(fileURL.path) (\(jpegData.count) bytes)"
        )
        result(fileURL.path)
      } catch {
        AutexDiagnosticsLogger.shared.log(
          "DIRECT-CAM-ERR",
          "Erro ao salvar JPEG: \(error.localizedDescription)"
        )
        result(
          FlutterError(
            code: "save_failed",
            message: error.localizedDescription,
            details: nil
          )
        )
      }
    }
    directVC.modalPresentationStyle = .fullScreen
    presenter.present(directVC, animated: true)
  }

  private static func swizzleFLTImagePickerPlugin() {
    guard let pluginClass: AnyClass = NSClassFromString("FLTImagePickerPlugin") else {
      AutexDiagnosticsLogger.shared.log(
        "CAM-SWIZZLE-ERR",
        "Classe FLTImagePickerPlugin NÃO encontrada no runtime!"
      )
      return
    }

    var swizzledPresenting = false
    var swizzledShowCamera = false

    typealias PresentingVCIMP = @convention(c) (AnyObject, Selector) -> UIViewController?
    let presentingSel = NSSelectorFromString("presentingViewControllerForImagePickerInNewWindow")
    if let method = class_getInstanceMethod(pluginClass, presentingSel) {
      let originalIMP = method_getImplementation(method)
      let original = unsafeBitCast(originalIMP, to: PresentingVCIMP.self)
      let block: @convention(block) (AnyObject) -> UIViewController? = { pluginInstance in
        let removeSel = NSSelectorFromString("removeInteractionBlocker")
        if pluginInstance.responds(to: removeSel) {
          _ = pluginInstance.perform(removeSel)
        }
        if let topVC = AutexCameraPresentationFixer.topMostMainViewController() {
          AutexDiagnosticsLogger.shared.log(
            "CAM-PRESENTER",
            "presentingViewControllerForImagePickerInNewWindow -> \(type(of: topVC)) na janela principal (.normal)"
          )
          return topVC
        }
        if let obj = pluginInstance as? NSObject,
           let provider = obj.value(forKey: "viewProvider") as? NSObject,
           let vc = provider.value(forKey: "viewController") as? UIViewController
        {
          let top = AutexCameraPresentationFixer.topPresentedController(from: vc)
          AutexDiagnosticsLogger.shared.log(
            "CAM-PRESENTER",
            "presentingViewControllerForImagePickerInNewWindow (fallback viewProvider) -> \(type(of: top))"
          )
          return top
        }
        return original(pluginInstance, presentingSel)
      }
      method_setImplementation(method, imp_implementationWithBlock(block))
      swizzledPresenting = true
    }

    typealias ShowCameraIMP =
      @convention(c) (AnyObject, Selector, Int, UIImagePickerController) -> Void
    let showCameraSel = NSSelectorFromString("showCamera:withImagePicker:")
    if let method = class_getInstanceMethod(pluginClass, showCameraSel) {
      let originalIMP = method_getImplementation(method)
      let original = unsafeBitCast(originalIMP, to: ShowCameraIMP.self)
      let block: @convention(block) (AnyObject, Int, UIImagePickerController) -> Void = {
        pluginInstance, device, picker in
        AutexDiagnosticsLogger.shared.log(
          "CAM-1-SHOW",
          "showCamera:withImagePicker: interceptado (device=\(device), useDirectCamera=\(AutexNativeAudioRecorder.shared.useDirectCameraForImagePicker))"
        )
        AutexCameraPresentationFixer.prepareAudioSessionForCamera()
        _ = AutexCameraPresentationFixer.inspectCameraSystem()

        // Se o modo Câmera Nativa Direta estiver ativo, substitui o UIImagePickerController
        // pela nossa AutexDirectCameraViewController e devolve a imagem ao FLTImagePickerPlugin!
        if AutexNativeAudioRecorder.shared.useDirectCameraForImagePicker {
          guard let presenter = AutexCameraPresentationFixer.topMostMainViewController() else {
            picker.modalPresentationStyle = .fullScreen
            original(pluginInstance, showCameraSel, device, picker)
            return
          }
          let initialPosition: AVCaptureDevice.Position = (device == 1) ? .front : .back
          let directVC = AutexDirectCameraViewController(initialPosition: initialPosition) {
            capturedImage in
            if let img = capturedImage,
               let delegate = pluginInstance as? (UIImagePickerControllerDelegate & UINavigationControllerDelegate)
            {
              AutexDiagnosticsLogger.shared.log(
                "DIRECT-CAM-CALLBACK",
                "Entregando UIImage (\(Int(img.size.width))x\(Int(img.size.height))) ao FLTImagePickerPlugin"
              )
              delegate.imagePickerController?(
                picker,
                didFinishPickingMediaWithInfo: [.originalImage: img]
              )
            } else if let delegate = pluginInstance as? (UIImagePickerControllerDelegate & UINavigationControllerDelegate) {
              AutexDiagnosticsLogger.shared.log(
                "DIRECT-CAM-CALLBACK",
                "Notificando cancelamento ao FLTImagePickerPlugin"
              )
              delegate.imagePickerControllerDidCancel?(picker)
            }
          }
          directVC.modalPresentationStyle = .fullScreen
          presenter.present(directVC, animated: true)
          return
        }

        picker.modalPresentationStyle = .fullScreen
        original(pluginInstance, showCameraSel, device, picker)
      }
      method_setImplementation(method, imp_implementationWithBlock(block))
      swizzledShowCamera = true
    }

    AutexDiagnosticsLogger.shared.log(
      "CAM-SWIZZLE",
      "FLTImagePickerPlugin swizzled: presentingVC=\(swizzledPresenting) showCamera=\(swizzledShowCamera)"
    )
  }

  private static func swizzleViewControllerPresent() {
    typealias PresentIMP =
      @convention(c) (UIViewController, Selector, UIViewController, Bool, (() -> Void)?) -> Void
    let presentSel = #selector(UIViewController.present(_:animated:completion:))
    guard let method = class_getInstanceMethod(UIViewController.self, presentSel) else {
      return
    }

    let originalIMP = method_getImplementation(method)
    let original = unsafeBitCast(originalIMP, to: PresentIMP.self)

    let block:
      @convention(block) (UIViewController, UIViewController, Bool, (() -> Void)?) -> Void = {
        presentingVC, vcToPresent, animated, completion in
        if let picker = vcToPresent as? UIImagePickerController, picker.sourceType == .camera {
          AutexCameraPresentationFixer.prepareAudioSessionForCamera()
          picker.modalPresentationStyle = .fullScreen
          picker.showsCameraControls = true

          let targetPresenter: UIViewController
          if presentingVC.isBeingDismissed
            || presentingVC.view.window == nil
            || presentingVC.view.window?.windowLevel != .normal
          {
            targetPresenter =
              AutexCameraPresentationFixer.topMostMainViewController() ?? presentingVC
          } else {
            targetPresenter = presentingVC
          }

          AutexDiagnosticsLogger.shared.log(
            "CAM-2-PRESENT",
            "Apresentando UIImagePickerController(.camera) style=\(picker.modalPresentationStyle.rawValue) em \(type(of: targetPresenter)) (windowLevel=\(targetPresenter.view.window?.windowLevel.rawValue ?? -1))"
          )

          let wrappedCompletion: () -> Void = {
            completion?()
            AutexCameraPresentationFixer.schedulePickerHierarchyInspection(picker: picker)
          }

          AutexCameraPresentationFixer.presentCameraPickerWhenReady(
            on: targetPresenter,
            picker: picker,
            animated: animated,
            presentSel: presentSel,
            original: original,
            completion: wrappedCompletion
          )
          return
        }

        original(presentingVC, presentSel, vcToPresent, animated, completion)
      }

    method_setImplementation(method, imp_implementationWithBlock(block))
  }

  private static func presentCameraPickerWhenReady(
    on candidatePresenter: UIViewController,
    picker: UIImagePickerController,
    animated: Bool,
    presentSel: Selector,
    original: @escaping @convention(c) (
      UIViewController, Selector, UIViewController, Bool, (() -> Void)?
    ) -> Void,
    completion: @escaping () -> Void,
    attempt: Int = 0
  ) {
    let resolved = topMostMainViewController() ?? candidatePresenter

    if let coordinator = resolved.transitionCoordinator, attempt < 6 {
      AutexDiagnosticsLogger.shared.log(
        "CAM-2-WAIT",
        "Aguardando transitionCoordinator ativo (tentativa \(attempt + 1))..."
      )
      coordinator.animate(alongsideTransition: nil) { _ in
        presentCameraPickerWhenReady(
          on: resolved,
          picker: picker,
          animated: animated,
          presentSel: presentSel,
          original: original,
          completion: completion,
          attempt: attempt + 1
        )
      }
      return
    }

    if let currentPresented = resolved.presentedViewController,
       currentPresented.isBeingDismissed,
       attempt < 6
    {
      AutexDiagnosticsLogger.shared.log(
        "CAM-2-WAIT",
        "presentedViewController ainda em dismissal (tentativa \(attempt + 1)); aguardando 0.15s..."
      )
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
        presentCameraPickerWhenReady(
          on: resolved,
          picker: picker,
          animated: animated,
          presentSel: presentSel,
          original: original,
          completion: completion,
          attempt: attempt + 1
        )
      }
      return
    }

    guard resolved.presentedViewController == nil,
          picker.presentingViewController == nil,
          !picker.isBeingPresented
    else {
      AutexDiagnosticsLogger.shared.log(
        "CAM-2-SKIP",
        "Presenter ocupado (\(String(describing: resolved.presentedViewController))) ou picker já apresentado; abortando apresentação."
      )
      return
    }

    original(resolved, presentSel, picker, animated, completion)
  }

  private static func schedulePickerHierarchyInspection(picker: UIImagePickerController) {
    for delay in [0.5, 1.5] {
      DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak picker] in
        guard let picker = picker, picker.viewIfLoaded?.window != nil else {
          AutexDiagnosticsLogger.shared.log(
            "CAM-3-TREE",
            "+\(delay)s: UIImagePickerController não está mais na janela."
          )
          return
        }
        var previewLayersInfo: [String] = []
        Self.collectPreviewLayers(in: picker.view.layer, into: &previewLayersInfo)
        AutexDiagnosticsLogger.shared.log(
          "CAM-3-TREE",
          "+\(delay)s: picker.frame=\(picker.view.frame) windowLevel=\(picker.view.window?.windowLevel.rawValue ?? -1) previewLayers=\(previewLayersInfo.isEmpty ? ["NENHUMA"] : previewLayersInfo)"
        )
      }
    }
  }

  private static func collectPreviewLayers(in layer: CALayer, into results: inout [String]) {
    if let preview = layer as? AVCaptureVideoPreviewLayer {
      let s = preview.session
      let conn = preview.connection
      results.append(
        "PreviewLayer(frame=\(preview.frame),hidden=\(preview.isHidden),opacity=\(preview.opacity),connActive=\(conn?.isActive ?? false),connEnabled=\(conn?.isEnabled ?? false),sessionRunning=\(s?.isRunning ?? false),sessionInterrupted=\(s?.isInterrupted ?? false),inputs=\(s?.inputs.count ?? 0))"
      )
    }
    for sub in layer.sublayers ?? [] {
      collectPreviewLayers(in: sub, into: &results)
    }
  }
}

// MARK: - Câmera Nativa Direta com HUD de Diagnóstico (AVCaptureSession + AVCaptureVideoPreviewLayer)

final class AutexDirectCameraViewController: UIViewController, AVCapturePhotoCaptureDelegate {
  private let session = AVCaptureSession()
  private let sessionQueue = DispatchQueue(label: "com.autex.direct_camera.session")
  private let photoOutput = AVCapturePhotoOutput()
  private var previewLayer: AVCaptureVideoPreviewLayer?
  private var currentPosition: AVCaptureDevice.Position
  private let onComplete: (UIImage?) -> Void

  private let previewContainer = UIView()
  private let statusLabel = UILabel()
  private let shutterButton = UIButton(type: .system)
  private let cancelButton = UIButton(type: .system)
  private let flipButton = UIButton(type: .system)
  private var isCapturing = false
  private var isSessionReady = false
  private var didComplete = false

  init(
    initialPosition: AVCaptureDevice.Position = .back,
    onComplete: @escaping (UIImage?) -> Void
  ) {
    self.currentPosition = initialPosition
    self.onComplete = onComplete
    super.init(nibName: nil, bundle: nil)
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .black
    setupUI()
    checkPermissionAndConfigure()
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    previewLayer?.frame = previewContainer.bounds
  }

  override func viewWillDisappear(_ animated: Bool) {
    super.viewWillDisappear(animated)
    let captureSession = session
    sessionQueue.async {
      if captureSession.isRunning {
        captureSession.stopRunning()
      }
    }
  }

  private func setupUI() {
    previewContainer.translatesAutoresizingMaskIntoConstraints = false
    previewContainer.backgroundColor = .black
    view.addSubview(previewContainer)

    let layer = AVCaptureVideoPreviewLayer(session: session)
    layer.videoGravity = .resizeAspectFill
    previewContainer.layer.addSublayer(layer)
    previewLayer = layer

    statusLabel.translatesAutoresizingMaskIntoConstraints = false
    statusLabel.numberOfLines = 0
    statusLabel.font = UIFont.monospacedSystemFont(ofSize: 11, weight: .medium)
    statusLabel.textColor = .green
    statusLabel.backgroundColor = UIColor.black.withAlphaComponent(0.65)
    statusLabel.textAlignment = .left
    statusLabel.layer.cornerRadius = 8
    statusLabel.layer.masksToBounds = true
    statusLabel.text = " [DIRECT-CAM] Inicializando AVCaptureSession..."
    #if !DEBUG
    statusLabel.isHidden = true
    #endif
    view.addSubview(statusLabel)

    let bottomBar = UIView()
    bottomBar.translatesAutoresizingMaskIntoConstraints = false
    bottomBar.backgroundColor = UIColor.black.withAlphaComponent(0.75)
    view.addSubview(bottomBar)

    cancelButton.translatesAutoresizingMaskIntoConstraints = false
    cancelButton.setTitle("Cancelar", for: .normal)
    cancelButton.setTitleColor(.white, for: .normal)
    cancelButton.titleLabel?.font = UIFont.systemFont(ofSize: 17, weight: .medium)
    cancelButton.addTarget(self, action: #selector(handleCancel), for: .touchUpInside)
    bottomBar.addSubview(cancelButton)

    shutterButton.translatesAutoresizingMaskIntoConstraints = false
    shutterButton.backgroundColor = .white
    shutterButton.layer.cornerRadius = 36
    shutterButton.layer.borderWidth = 4
    shutterButton.layer.borderColor = UIColor.lightGray.cgColor
    shutterButton.isEnabled = false
    shutterButton.alpha = 0.5
    shutterButton.addTarget(self, action: #selector(handleShutter), for: .touchUpInside)
    bottomBar.addSubview(shutterButton)

    flipButton.translatesAutoresizingMaskIntoConstraints = false
    flipButton.setTitle("Virar", for: .normal)
    flipButton.setTitleColor(.white, for: .normal)
    flipButton.titleLabel?.font = UIFont.systemFont(ofSize: 17, weight: .medium)
    flipButton.addTarget(self, action: #selector(handleFlip), for: .touchUpInside)
    bottomBar.addSubview(flipButton)

    NSLayoutConstraint.activate([
      previewContainer.topAnchor.constraint(equalTo: view.topAnchor),
      previewContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      previewContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      previewContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor),

      statusLabel.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
      statusLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
      statusLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),

      bottomBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      bottomBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      bottomBar.bottomAnchor.constraint(equalTo: view.bottomAnchor),
      bottomBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -110),

      shutterButton.centerXAnchor.constraint(equalTo: bottomBar.centerXAnchor),
      shutterButton.topAnchor.constraint(equalTo: bottomBar.topAnchor, constant: 18),
      shutterButton.widthAnchor.constraint(equalToConstant: 72),
      shutterButton.heightAnchor.constraint(equalToConstant: 72),

      cancelButton.leadingAnchor.constraint(equalTo: bottomBar.leadingAnchor, constant: 24),
      cancelButton.centerYAnchor.constraint(equalTo: shutterButton.centerYAnchor),

      flipButton.trailingAnchor.constraint(equalTo: bottomBar.trailingAnchor, constant: -24),
      flipButton.centerYAnchor.constraint(equalTo: shutterButton.centerYAnchor),
    ])
  }

  private func updateStatus(_ text: String, isError: Bool = false) {
    AutexDiagnosticsLogger.shared.log(isError ? "DIRECT-CAM-ERR" : "DIRECT-CAM", text)
    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      self.statusLabel.textColor = isError ? .systemRed : .systemGreen
      self.statusLabel.text = " \(text) "
      #if !DEBUG
      self.statusLabel.isHidden = !isError
      #endif
    }
  }

  private func setShutterReady(_ ready: Bool) {
    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      self.isSessionReady = ready
      self.shutterButton.isEnabled = ready && !self.didComplete
      self.shutterButton.alpha = self.shutterButton.isEnabled ? 1.0 : 0.5
    }
  }

  private func completeOnce(with image: UIImage?) {
    guard !didComplete else { return }
    didComplete = true
    setShutterReady(false)
    cancelButton.isEnabled = false
    let completion = onComplete
    dismiss(animated: true) {
      completion(image)
    }
  }

  private func checkPermissionAndConfigure() {
    let status = AVCaptureDevice.authorizationStatus(for: .video)
    switch status {
    case .authorized:
      configureSession(position: currentPosition)
    case .notDetermined:
      updateStatus("Solicitando permissão de câmera...")
      AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
        guard let self = self else { return }
        if granted {
          self.configureSession(position: self.currentPosition)
        } else {
          self.updateStatus("Permissão de câmera NEGADA.", isError: true)
        }
      }
    case .denied, .restricted:
      updateStatus("Permissão de câmera negada/restrita nos Ajustes do iOS.", isError: true)
    @unknown default:
      updateStatus("Status de permissão desconhecido.", isError: true)
    }
  }

  private func configureSession(position: AVCaptureDevice.Position) {
    setShutterReady(false)
    let captureSession = session
    let output = photoOutput
    sessionQueue.async { [weak self] in
      guard let self = self else { return }

      captureSession.beginConfiguration()
      captureSession.automaticallyConfiguresApplicationAudioSession = false
      captureSession.sessionPreset = .photo

      for input in captureSession.inputs {
        captureSession.removeInput(input)
      }

      guard let device = AVCaptureDevice.default(
        .builtInWideAngleCamera,
        for: .video,
        position: position
      ) ?? AVCaptureDevice.default(for: .video) else {
        captureSession.commitConfiguration()
        self.setShutterReady(false)
        self.updateStatus("Nenhuma câmera encontrada para position=\(position.rawValue)", isError: true)
        return
      }

      do {
        let input = try AVCaptureDeviceInput(device: device)
        if captureSession.canAddInput(input) {
          captureSession.addInput(input)
        } else {
          captureSession.commitConfiguration()
          self.setShutterReady(false)
          self.updateStatus("canAddInput retornou false para \(device.localizedName)", isError: true)
          return
        }
      } catch {
        captureSession.commitConfiguration()
        self.setShutterReady(false)
        self.updateStatus("Erro em AVCaptureDeviceInput: \(error.localizedDescription)", isError: true)
        return
      }

      if !captureSession.outputs.contains(output) {
        if captureSession.canAddOutput(output) {
          captureSession.addOutput(output)
        }
      }

      captureSession.commitConfiguration()

      if !captureSession.isRunning {
        captureSession.startRunning()
      }

      let isRun = captureSession.isRunning
      let isInt = captureSession.isInterrupted
      self.setShutterReady(isRun)
      self.updateStatus(
        "Câmera ativa: \(device.localizedName) | running=\(isRun) | interrupted=\(isInt)"
      )
    }
  }

  @objc private func handleCancel() {
    completeOnce(with: nil)
  }

  @objc private func handleFlip() {
    guard !isCapturing, !didComplete else { return }
    currentPosition = (currentPosition == .back) ? .front : .back
    configureSession(position: currentPosition)
  }

  @objc private func handleShutter() {
    guard !isCapturing, !didComplete, isSessionReady, session.isRunning,
          let connection = photoOutput.connection(with: .video),
          connection.isEnabled, connection.isActive
    else {
      updateStatus("Câmera ainda inicializando ou indisponível.", isError: true)
      return
    }
    isCapturing = true
    updateStatus("Capturando foto...")
    let settings = AVCapturePhotoSettings()
    photoOutput.capturePhoto(with: settings, delegate: self)
  }

  func photoOutput(
    _ output: AVCapturePhotoOutput,
    didFinishProcessingPhoto photo: AVCapturePhoto,
    error: Error?
  ) {
    isCapturing = false
    if let error = error {
      updateStatus("Erro na captura: \(error.localizedDescription)", isError: true)
      return
    }
    guard let data = photo.fileDataRepresentation(),
          let rawImage = UIImage(data: data)
    else {
      updateStatus("Falha ao extrair bytes da foto.", isError: true)
      return
    }
    let normalized = Self.normalizeOrientation(rawImage)
    completeOnce(with: normalized)
  }

  private static func normalizeOrientation(_ image: UIImage) -> UIImage {
    if image.imageOrientation == .up { return image }
    UIGraphicsBeginImageContextWithOptions(image.size, false, image.scale)
    image.draw(in: CGRect(origin: .zero, size: image.size))
    let normalized = UIGraphicsGetImageFromCurrentImageContext()
    UIGraphicsEndImageContext()
    return normalized ?? image
  }
}

// MARK: - Stripe CardForm PostalCode & DarkMode Fixer

private enum StripeCardFormPostalCodeRemover {
  private static var installed = false

  static func install() {
    guard !installed else { return }
    installed = true

    guard let postalCodeClass: AnyClass =
      NSClassFromString("StripePaymentsUI.STPPostalCodeInputTextField")
      ?? NSClassFromString("_TtC16StripePaymentsUI27STPPostalCodeInputTextField")
    else {
      return
    }

    swizzle(
      cls: postalCodeClass,
      original: #selector(UIView.didMoveToWindow),
      swizzled: #selector(UIView.autoscan_postalCode_didMoveToWindow)
    )
    swizzle(
      cls: postalCodeClass,
      original: #selector(UIView.layoutSubviews),
      swizzled: #selector(UIView.autoscan_postalCode_layoutSubviews)
    )
  }

  private static func swizzle(cls: AnyClass, original: Selector, swizzled: Selector) {
    guard let originalMethod = class_getInstanceMethod(cls, original),
          let swizzledMethod = class_getInstanceMethod(UIView.self, swizzled)
    else {
      return
    }

    let didAdd = class_addMethod(
      cls,
      original,
      method_getImplementation(swizzledMethod),
      method_getTypeEncoding(swizzledMethod)
    )

    if didAdd {
      class_replaceMethod(
        cls,
        swizzled,
        method_getImplementation(originalMethod),
        method_getTypeEncoding(originalMethod)
      )
    } else {
      method_exchangeImplementations(originalMethod, swizzledMethod)
    }
  }
}

extension UIView {
  @objc fileprivate func autoscan_postalCode_didMoveToWindow() {
    self.autoscan_postalCode_didMoveToWindow()
    self.autoscan_hidePostalCodeRowIfNeeded()
  }

  @objc fileprivate func autoscan_postalCode_layoutSubviews() {
    self.autoscan_postalCode_layoutSubviews()
    self.autoscan_hidePostalCodeRowIfNeeded()
  }

  fileprivate func autoscan_hidePostalCodeRowIfNeeded() {
    guard String(describing: type(of: self)).contains("STPPostalCodeInputTextField") else {
      return
    }
    var ancestor: UIView? = self.superview
    while let view = ancestor {
      if String(describing: type(of: view)).contains("STPCardFormView") {
        view.autoscan_applyReadableCardFormColors()
        break
      }
      ancestor = view.superview
    }
    if !self.isHidden {
      self.isHidden = true
    }
    if self.isFirstResponder {
      _ = self.resignFirstResponder()
    }
    if let rowView = self.superview as? UIStackView {
      if !rowView.isHidden {
        rowView.isHidden = true
        rowView.invalidateIntrinsicContentSize()
        rowView.superview?.invalidateIntrinsicContentSize()
        rowView.superview?.setNeedsLayout()
      }
      self.removeFromSuperview()
    }
  }

  fileprivate func autoscan_applyReadableCardFormColors() {
    if #available(iOS 13.0, *) {
      if self.overrideUserInterfaceStyle != .light {
        self.overrideUserInterfaceStyle = .light
      }
    }
    let textColor = UIColor(red: 0.11, green: 0.11, blue: 0.12, alpha: 1.0)
    let placeholderColor = UIColor(red: 0.42, green: 0.45, blue: 0.50, alpha: 1.0)
    let cursorColor = UIColor(red: 0.86, green: 0.15, blue: 0.15, alpha: 1.0)

    func styleSubviews(in root: UIView) {
      if #available(iOS 13.0, *) {
        if root.overrideUserInterfaceStyle != .light {
          root.overrideUserInterfaceStyle = .light
        }
      }
      if let tf = root as? UITextField {
        if tf.textColor != textColor {
          tf.textColor = textColor
        }
        tf.tintColor = cursorColor
        if let ph = tf.placeholder, !ph.isEmpty {
          tf.attributedPlaceholder = NSAttributedString(
            string: ph,
            attributes: [.foregroundColor: placeholderColor]
          )
        }
      }
      for child in root.subviews {
        styleSubviews(in: child)
      }
    }

    styleSubviews(in: self)
  }
}
