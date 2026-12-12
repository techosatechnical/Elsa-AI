import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_soloud/flutter_soloud.dart';
import 'package:record/record.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../data/bk_college_data.dart';
import '../models/app_settings.dart';
import '../models/chat_message.dart';
import 'arduino_service.dart';

enum LiveConnectionState { disconnected, connecting, listening, speaking, error }

/// Bidirectional real-time voice & tool-calling client for the
/// Gemini Multimodal Live API (`BidiGenerateContent` WebSocket).
///
/// Uses NIRA AI's unbreakable playback & live transcript architecture:
/// - `flutter_soloud` native C++ `setBufferStream` (`BufferType.s16le`, `BufferingType.released`)
///   for gap-free, stutter-free 24 kHz mono PCM playback
/// - Strict microphone lock during model turn + playback + 350ms acoustic grace period
///   so speaker audio never echoes back or breaks the AI's voice
/// - 15s response watchdog for automatic recovery
/// - Arduino Mega function calling & synchronized `Talking` / `stop Talking` gestures
class GeminiLiveService extends ChangeNotifier {
  static const int _micSampleRate = 16000;
  static const int _outputSampleRate = 24000;
  static const Duration _acousticGracePeriod = Duration(milliseconds: 350);
  static const Duration _responseWatchdogTimeout = Duration(seconds: 15);
  static const int _micFrameBytes = 3200; // 100ms @ 16kHz 16-bit mono PCM
  static const int _preBufferBytes = 12000; // 250ms @ 24kHz 16-bit mono PCM cushion

  final ArduinoService arduinoService;

  WebSocketChannel? _channel;
  StreamSubscription? _wsSub;

  final AudioRecorder _recorder = AudioRecorder();
  StreamSubscription<Uint8List>? _micSub;

  final SoLoud _soloud = SoLoud.instance;
  bool _soloudInitialized = false;
  AudioSource? _activeStream;
  SoundHandle? _activeSoundHandle;

  LiveConnectionState _state = LiveConnectionState.disconnected;
  String? _errorMessage;
  bool _isMicMuted = false;
  bool _setupComplete = false;
  bool _enableTalkingGestures = true;

  // NIRA playback & echo-lock state
  bool _isPlaying = false;
  bool _isModelResponding = false;
  bool _isMicrophoneLocked = false;

  double _inputLevel = 0.0;
  double _outputLevel = 0.0;

  Timer? _outputDecayTimer;
  Timer? _playbackPollTimer;
  Timer? _gracePeriodTimer;
  Timer? _responseWatchdogTimer;
  Timer? _clearTranscriptTimer;

  String _currentModelTurnRaw = '';
  String _liveTranscript = '';
  final List<int> _micBuffer = [];
  final List<int> _audioPreBuffer = [];

  final List<ChatMessage> _messages = [];
  String? _activeUserMsgId;
  String? _activeElsaMsgId;

  LiveConnectionState get state => _state;
  String? get errorMessage => _errorMessage;
  bool get isConnected =>
      _state == LiveConnectionState.listening ||
      _state == LiveConnectionState.speaking;
  bool get isConnecting => _state == LiveConnectionState.connecting;
  bool get isSpeaking => _state == LiveConnectionState.speaking;
  bool get isMicMuted => _isMicMuted;
  double get inputLevel => _inputLevel;
  double get outputLevel => _outputLevel;
  String get liveTranscript => _liveTranscript;
  List<ChatMessage> get messages => List.unmodifiable(_messages);

  GeminiLiveService({required this.arduinoService}) {
    _initAudio();
  }

  Future<void> _initAudio() async {
    if (_soloudInitialized) return;
    try {
      await _soloud.init();
      _soloudInitialized = true;
    } catch (_) {}
  }

  void clearMessages() {
    _messages.clear();
    _activeUserMsgId = null;
    _activeElsaMsgId = null;
    notifyListeners();
  }

  Future<void> connect(AppSettings settings) async {
    final apiKey = AppSettings.geminiApiKey.trim();
    if (apiKey.isEmpty) {
      _state = LiveConnectionState.error;
      _errorMessage =
          'Missing GEMINI_API_KEY. Pass --dart-define=GEMINI_API_KEY=... in run/build command.';
      notifyListeners();
      return;
    }

    await disconnect();

    _enableTalkingGestures = settings.enableTalkingGestures;
    _state = LiveConnectionState.connecting;
    _errorMessage = null;
    _setupComplete = false;
    notifyListeners();

    try {
      await _initAudio();

      final apiVersion =
          settings.modelName.contains('gemini-3.1') ? 'v1alpha' : 'v1beta';
      final uri = Uri.parse(
        'wss://generativelanguage.googleapis.com/ws/'
        'google.ai.generativelanguage.$apiVersion.GenerativeService.'
        'BidiGenerateContent?key=${Uri.encodeQueryComponent(apiKey)}',
      );

      _channel = WebSocketChannel.connect(uri);
      await _channel!.ready;

      _wsSub = _channel!.stream.listen(
        _handleServerMessage,
        onError: (Object error) {
          _errorMessage = 'WebSocket error: $error';
          _state = LiveConnectionState.error;
          _cleanupSession();
          notifyListeners();
        },
        onDone: () {
          final closeCode = _channel?.closeCode;
          final closeReason = _channel?.closeReason;
          if (_state != LiveConnectionState.disconnected &&
              _state != LiveConnectionState.error) {
            if (closeCode != null && closeCode != 1000) {
              _errorMessage =
                  'Session closed ($closeCode): ${closeReason ?? "Check GEMINI_API_KEY"}';
              _state = LiveConnectionState.error;
            } else {
              _state = LiveConnectionState.disconnected;
            }
          }
          _cleanupSession();
          notifyListeners();
        },
      );

      _sendSetup(settings);
    } catch (e) {
      _errorMessage = 'Failed to connect: $e';
      _state = LiveConnectionState.error;
      _cleanupSession();
      notifyListeners();
    }
  }

  void _sendSetup(AppSettings settings) {
    final modelPath = settings.modelName.startsWith('models/')
        ? settings.modelName
        : 'models/${settings.modelName}';

    final languageOverride = switch (settings.languageMode) {
      LanguageMode.bilingual => '',
      LanguageMode.english =>
        '\nOVERRIDE: Always respond in clear, friendly, concise English.',
      LanguageMode.malayalam =>
        '\nOVERRIDE: Always respond in natural, friendly, conversational Malayalam (മലയാളം).',
    };

    final systemPrompt = '${BkCollegeData.systemInstruction}$languageOverride';

    final Map<String, dynamic> generationConfig = {
      'responseModalities': ['AUDIO'],
      'speechConfig': {
        'voiceConfig': {
          'prebuiltVoiceConfig': {
            'voiceName': settings.voiceName,
          },
        },
      },
    };

    if (modelPath.contains('gemini-3.1')) {
      generationConfig['thinkingConfig'] = {'thinkingLevel': 'minimal'};
    } else if (modelPath.contains('gemini-2.5')) {
      generationConfig['thinkingConfig'] = {'thinkingBudget': 0};
    }

    final setupPayload = {
      'setup': {
        'model': modelPath,
        'generationConfig': generationConfig,
        'systemInstruction': {
          'parts': [
            {'text': systemPrompt},
          ],
        },
        'inputAudioTranscription': {},
        'outputAudioTranscription': {},
        'realtimeInputConfig': {
          'automaticActivityDetection': {
            'disabled': false,
            'startOfSpeechSensitivity': 'START_SENSITIVITY_HIGH',
            'endOfSpeechSensitivity': 'END_SENSITIVITY_HIGH',
            'prefixPaddingMs': 200,
            'silenceDurationMs': 500,
          },
        },
        'tools': [
          {
            'functionDeclarations': [
              {
                'name': 'say_hi',
                'description':
                    'Wave the robot left hand to say hi or greet someone.',
              },
              {
                'name': 'look_around',
                'description':
                    'Sweep the robot neck servo left, right, and back to center to look around.',
              },
              {
                'name': 'move_robot',
                'description':
                    'Move the robot wheels forward, backward, left, right, or stop.',
                'parameters': {
                  'type': 'OBJECT',
                  'properties': {
                    'direction': {
                      'type': 'STRING',
                      'enum': ['forward', 'backward', 'left', 'right', 'stop'],
                      'description': 'Movement direction or stop.',
                    },
                  },
                  'required': ['direction'],
                },
              },
              {
                'name': 'control_servos',
                'description':
                    'Set safe angles for the robot neck, left hand, or right hand servos within mechanical limits.',
                'parameters': {
                  'type': 'OBJECT',
                  'properties': {
                    'neck': {
                      'type': 'INTEGER',
                      'description':
                          'Neck angle strictly between 45 and 135 degrees (45=right, 90=center, 135=left).',
                    },
                    'left_hand': {
                      'type': 'INTEGER',
                      'description':
                          'Left hand servo angle strictly between 0 and 90 degrees (0=down, 90=up).',
                    },
                    'right_hand': {
                      'type': 'INTEGER',
                      'description':
                          'Right hand servo angle strictly between 70 and 150 degrees (70=down, 150=up).',
                    },
                  },
                },
              },
              {
                'name': 'set_surveillance_mode',
                'description':
                    'Turn autonomous ultrasonic obstacle-avoidance surveillance mode on or off.',
                'parameters': {
                  'type': 'OBJECT',
                  'properties': {
                    'enabled': {
                      'type': 'BOOLEAN',
                      'description':
                          'true to activate surveillance mode, false to deactivate.',
                    },
                  },
                  'required': ['enabled'],
                },
              },
            ],
          },
        ],
      },
    };

    _sendJson(setupPayload);
  }

  void _sendJson(Map<String, dynamic> payload) {
    final ch = _channel;
    if (ch == null) return;
    try {
      ch.sink.add(jsonEncode(payload));
    } catch (_) {}
  }

  void _resetResponseWatchdog() {
    _responseWatchdogTimer?.cancel();
    _responseWatchdogTimer = Timer(_responseWatchdogTimeout, () {
      if (_isModelResponding ||
          _state == LiveConnectionState.speaking ||
          _isMicrophoneLocked) {
        _gracePeriodTimer?.cancel();
        _stopPlayback();
        _isModelResponding = false;
        _isMicrophoneLocked = false;
        if (_state == LiveConnectionState.speaking) {
          _state = LiveConnectionState.listening;
        }
        arduinoService.stopTalking();
        notifyListeners();
      }
    });
  }

  void _cancelResponseWatchdog() {
    _responseWatchdogTimer?.cancel();
    _responseWatchdogTimer = null;
  }

  Future<void> _startMicrophone() async {
    try {
      final hasPerm = await _recorder.hasPermission();
      if (!hasPerm) {
        _errorMessage = 'Microphone permission denied.';
        _state = LiveConnectionState.error;
        notifyListeners();
        return;
      }

      final stream = await _recorder.startStream(
        const RecordConfig(
          encoder: AudioEncoder.pcm16bits,
          sampleRate: _micSampleRate,
          numChannels: 1,
        ),
      );

      _micSub = stream.listen(
        (Uint8List chunk) {
          // Strict NIRA acoustic echo lock: never send mic while Elsa is
          // responding, playing audio, or inside the 350ms grace period.
          if (!_setupComplete ||
              _isMicMuted ||
              _isMicrophoneLocked ||
              _isPlaying ||
              _isModelResponding ||
              _state == LiveConnectionState.speaking) {
            _inputLevel = 0.0;
            _micBuffer.clear();
            return;
          }

          _micBuffer.addAll(chunk);
          while (_micBuffer.length >= _micFrameBytes) {
            final frame = Uint8List.fromList(
              _micBuffer.sublist(0, _micFrameBytes),
            );
            _micBuffer.removeRange(0, _micFrameBytes);

            _inputLevel = _computeRmsPcm16(frame);

            _sendJson({
              'realtimeInput': {
                'audio': {
                  'mimeType': 'audio/pcm;rate=16000',
                  'data': base64Encode(frame),
                },
              },
            });
            notifyListeners();
          }
        },
        onError: (_) {},
      );
    } catch (e) {
      _errorMessage = 'Microphone start failed: $e';
      _state = LiveConnectionState.error;
      notifyListeners();
    }
  }

  void toggleMute() {
    _isMicMuted = !_isMicMuted;
    if (_isMicMuted) _inputLevel = 0.0;
    notifyListeners();
  }

  void sendTextMessage(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty || !isConnected) return;

    _isModelResponding = true;
    _isMicrophoneLocked = true;
    _gracePeriodTimer?.cancel();
    _resetResponseWatchdog();

    _activeUserMsgId = null;
    _messages.add(
      ChatMessage(
        id: 'user_${DateTime.now().microsecondsSinceEpoch}',
        sender: MessageSender.user,
        text: trimmed,
      ),
    );
    _trimMessages();
    notifyListeners();

    _sendJson({
      'clientContent': {
        'turns': [
          {
            'role': 'user',
            'parts': [
              {'text': trimmed},
            ],
          },
        ],
        'turnComplete': true,
      },
    });
  }

  String _cleanTranscript(String raw) {
    return raw
        .replaceAll(RegExp(r'\*\*|\*|__|`|#'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  void _handleServerMessage(dynamic raw) {
    try {
      final String text;
      if (raw is String) {
        text = raw;
      } else if (raw is List<int>) {
        text = utf8.decode(raw);
      } else {
        return;
      }

      final Map<String, dynamic> data = jsonDecode(text);

      if (data.containsKey('error')) {
        final err = data['error'];
        final message =
            err is Map ? (err['message'] ?? err.toString()) : err.toString();
        _errorMessage = 'API Error: $message';
        _state = LiveConnectionState.error;
        _cleanupSession();
        notifyListeners();
        return;
      }

      if (data.containsKey('setupComplete')) {
        _setupComplete = true;
        _state = LiveConnectionState.listening;
        _startMicrophone();
        notifyListeners();
        return;
      }

      if (data['toolCall'] != null) {
        final toolCall = data['toolCall'] as Map<String, dynamic>;
        final calls = (toolCall['functionCalls'] as List?) ?? [];
        for (final call in calls) {
          if (call is Map<String, dynamic>) {
            _executeToolCall(call);
          }
        }
        return;
      }

      final serverContent = data['serverContent'] as Map<String, dynamic>?;
      if (serverContent == null) return;

      if (serverContent['interrupted'] == true) {
        _cancelResponseWatchdog();
        _handleInterruption();
      }

      // User speech transcription
      final inputTrans =
          serverContent['inputTranscription'] as Map<String, dynamic>?;
      if (inputTrans != null && inputTrans['text'] is String) {
        final chunk = inputTrans['text'] as String;
        if (chunk.isNotEmpty) {
          _appendTranscript(MessageSender.user, chunk);
        }
      }

      // Model speech transcription (handles both outputTranscription & outputAudioTranscription)
      String? outputChunk;
      final outTrans =
          serverContent['outputTranscription'] as Map<String, dynamic>?;
      final outAudioTrans =
          serverContent['outputAudioTranscription'] as Map<String, dynamic>?;
      if (outTrans != null && outTrans['text'] is String) {
        outputChunk = outTrans['text'] as String;
      } else if (outAudioTrans != null && outAudioTrans['text'] is String) {
        outputChunk = outAudioTrans['text'] as String;
      }

      if (outputChunk != null && outputChunk.isNotEmpty) {
        _appendLiveElsaText(outputChunk);
      }

      // Model turn parts (audio chunks + optional text fallback)
      final modelTurn = serverContent['modelTurn'] as Map<String, dynamic>?;
      if (modelTurn != null && modelTurn['parts'] is List) {
        _isModelResponding = true;
        _isMicrophoneLocked = true;
        _gracePeriodTimer?.cancel();

        for (final part in (modelTurn['parts'] as List)) {
          if (part is! Map<String, dynamic>) continue;
          final isThought = part['thought'] == true;
          if (part['text'] is String &&
              !isThought &&
              outputChunk == null) {
            final fallbackText = part['text'] as String;
            if (fallbackText.isNotEmpty) {
              _appendLiveElsaText(fallbackText);
            }
          }
          final inlineData = part['inlineData'] as Map<String, dynamic>?;
          if (inlineData != null && inlineData['data'] is String) {
            final mime = (inlineData['mimeType'] as String?) ?? '';
            if (mime.startsWith('audio/pcm') || mime.isEmpty) {
              final pcmBytes = base64Decode(inlineData['data'] as String);
              _feedSoloudPcm24k(pcmBytes);
            }
          }
        }
      }

      if (serverContent['turnComplete'] == true) {
        _cancelResponseWatchdog();
        _isModelResponding = false;
        _activeUserMsgId = null;
        _activeElsaMsgId = null;
        _currentModelTurnRaw = '';

        // Flush any short audio still waiting in the pre-buffer cushion
        _flushPreBufferAndStart();

        if (_activeStream != null) {
          try {
            _soloud.setDataIsEnded(_activeStream!);
          } catch (_) {}
          _waitForPlaybackToFinish();
        } else {
          _onPlaybackCompleted();
        }
      } else {
        _resetResponseWatchdog();
      }
    } catch (_) {}
  }

  void _appendLiveElsaText(String chunk) {
    _clearTranscriptTimer?.cancel();
    _currentModelTurnRaw += chunk;
    final cleaned = _cleanTranscript(_currentModelTurnRaw);
    if (cleaned.isNotEmpty) {
      _liveTranscript = cleaned;
    }
    _appendTranscript(MessageSender.elsa, chunk);
  }

  /// Streams raw 24kHz mono 16-bit LE PCM into SoLoud's C++ buffer stream
  /// with a 250ms pre-buffer cushion so brief model pauses on numbers or
  /// special characters never starve the audio output.
  void _feedSoloudPcm24k(Uint8List pcmBytes) {
    if (pcmBytes.length < 2 || !_soloudInitialized) return;
    _clearTranscriptTimer?.cancel();

    try {
      if (_activeStream == null) {
        _audioPreBuffer.addAll(pcmBytes);
        if (_audioPreBuffer.length >= _preBufferBytes) {
          _flushPreBufferAndStart();
        }
      } else {
        _soloud.addAudioDataStream(_activeStream!, pcmBytes);
      }
    } catch (_) {}

    _outputLevel = _computeRmsPcm16(pcmBytes);
    _outputDecayTimer?.cancel();
    _outputDecayTimer = Timer(const Duration(milliseconds: 220), () {
      _outputLevel = 0.0;
      notifyListeners();
    });
    notifyListeners();
  }

  void _flushPreBufferAndStart() {
    if (_activeStream != null || _audioPreBuffer.isEmpty || !_soloudInitialized) {
      return;
    }
    try {
      final initialChunk = Uint8List.fromList(_audioPreBuffer);
      _audioPreBuffer.clear();

      _activeStream = _soloud.setBufferStream(
        sampleRate: _outputSampleRate,
        channels: Channels.mono,
        format: BufferType.s16le,
        bufferingType: BufferingType.released,
      );
      _soloud.addAudioDataStream(_activeStream!, initialChunk);
      _activeSoundHandle = _soloud.play(_activeStream!);

      _isPlaying = true;
      if (_state != LiveConnectionState.speaking) {
        _state = LiveConnectionState.speaking;
        if (_enableTalkingGestures) {
          arduinoService.startTalking();
        }
      }
      notifyListeners();
    } catch (_) {}
  }

  /// Polls SoLoud every 100ms until the active voice handle has completely
  /// finished playing all buffered audio (never cutting off the end of speech).
  void _waitForPlaybackToFinish() {
    _playbackPollTimer?.cancel();
    _playbackPollTimer = Timer.periodic(
      const Duration(milliseconds: 100),
      (timer) {
        final handle = _activeSoundHandle;
        if (handle == null || !_soloud.getIsValidVoiceHandle(handle)) {
          timer.cancel();
          _playbackPollTimer = null;
          _onPlaybackCompleted();
        }
      },
    );
  }

  void _onPlaybackCompleted() {
    _isPlaying = false;
    _activeSoundHandle = null;
    if (_activeStream != null) {
      try {
        _soloud.disposeSource(_activeStream!);
      } catch (_) {}
      _activeStream = null;
    }

    _outputLevel = 0.0;
    if (_state == LiveConnectionState.speaking) {
      _state = LiveConnectionState.listening;
    }
    arduinoService.stopTalking();
    notifyListeners();

    _scheduleMicrophoneUnlock();

    _clearTranscriptTimer?.cancel();
    _clearTranscriptTimer = Timer(const Duration(milliseconds: 3500), () {
      if (!_isPlaying && !_isModelResponding) {
        _liveTranscript = '';
        notifyListeners();
      }
    });
  }

  void _scheduleMicrophoneUnlock() {
    _gracePeriodTimer?.cancel();
    _gracePeriodTimer = Timer(_acousticGracePeriod, () {
      _isMicrophoneLocked = false;
      notifyListeners();
    });
  }

  void _stopPlayback() {
    _playbackPollTimer?.cancel();
    _playbackPollTimer = null;
    _gracePeriodTimer?.cancel();
    _audioPreBuffer.clear();
    _isPlaying = false;
    _isModelResponding = false;
    _outputLevel = 0.0;

    if (_activeSoundHandle != null) {
      try {
        _soloud.stop(_activeSoundHandle!);
      } catch (_) {}
      _activeSoundHandle = null;
    }
    if (_activeStream != null) {
      try {
        _soloud.disposeSource(_activeStream!);
      } catch (_) {}
      _activeStream = null;
    }
  }

  void _handleInterruption() {
    _stopPlayback();
    _isMicrophoneLocked = false;
    _clearTranscriptTimer?.cancel();
    _activeElsaMsgId = null;
    _currentModelTurnRaw = '';
    _liveTranscript = '';
    if (_state == LiveConnectionState.speaking) {
      _state = LiveConnectionState.listening;
    }
    arduinoService.stopTalking();
    notifyListeners();
  }

  Future<void> _executeToolCall(Map<String, dynamic> call) async {
    final id = call['id'] as String? ?? '';
    final name = call['name'] as String? ?? '';
    final args = (call['args'] as Map<String, dynamic>?) ?? {};

    String resultMsg = 'Executed $name';
    try {
      switch (name) {
        case 'say_hi':
          await arduinoService.sayHi();
          resultMsg = 'Waved left hand to say hi.';
          break;
        case 'look_around':
          await arduinoService.lookAround();
          resultMsg = 'Looked around with neck servo.';
          break;
        case 'move_robot':
          final dir = (args['direction'] as String? ?? 'stop').toLowerCase();
          switch (dir) {
            case 'forward':
              await arduinoService.moveForward();
              resultMsg = 'Moving forward.';
              break;
            case 'backward':
              await arduinoService.moveBackward();
              resultMsg = 'Moving backward.';
              break;
            case 'left':
              await arduinoService.moveLeft();
              resultMsg = 'Turning left.';
              break;
            case 'right':
              await arduinoService.moveRight();
              resultMsg = 'Turning right.';
              break;
            default:
              await arduinoService.stopMovement();
              resultMsg = 'Stopped robot movement.';
          }
          break;
        case 'control_servos':
          final neck = (args['neck'] as num?)?.toInt();
          final left = (args['left_hand'] as num?)?.toInt();
          final right = (args['right_hand'] as num?)?.toInt();
          await arduinoService.setServos(
            neck: neck,
            leftHand: left,
            rightHand: right,
          );
          resultMsg =
              'Servos updated (neck: ${neck ?? "-"}, left: ${left ?? "-"}, right: ${right ?? "-"}).';
          break;
        case 'set_surveillance_mode':
          final enabled = args['enabled'] == true;
          await arduinoService.setSurveillanceMode(enabled);
          resultMsg = enabled
              ? 'Surveillance mode activated.'
              : 'Surveillance mode deactivated.';
          break;
        default:
          resultMsg = 'Unknown function $name';
      }
    } catch (e) {
      resultMsg = 'Error executing $name: $e';
    }

    _messages.add(
      ChatMessage(
        id: 'sys_${DateTime.now().microsecondsSinceEpoch}',
        sender: MessageSender.system,
        text: '🤖 Arduino: $resultMsg',
      ),
    );
    _trimMessages();
    notifyListeners();

    _sendJson({
      'toolResponse': {
        'functionResponses': [
          {
            'id': id,
            'name': name,
            'response': {'result': resultMsg},
          },
        ],
      },
    });
  }

  void _appendTranscript(MessageSender sender, String chunk) {
    final isUser = sender == MessageSender.user;
    final activeId = isUser ? _activeUserMsgId : _activeElsaMsgId;

    if (isUser) {
      _activeElsaMsgId = null;
    } else {
      _activeUserMsgId = null;
    }

    if (activeId != null) {
      final idx = _messages.indexWhere((m) => m.id == activeId);
      if (idx != -1) {
        _messages[idx] = _messages[idx].copyWith(
          text: _messages[idx].text + chunk,
        );
        notifyListeners();
        return;
      }
    }

    final newId = '${sender.name}_${DateTime.now().microsecondsSinceEpoch}';
    if (isUser) {
      _activeUserMsgId = newId;
    } else {
      _activeElsaMsgId = newId;
    }

    _messages.add(ChatMessage(id: newId, sender: sender, text: chunk));
    _trimMessages();
    notifyListeners();
  }

  void _trimMessages() {
    while (_messages.length > 60) {
      _messages.removeAt(0);
    }
  }

  double _computeRmsPcm16(Uint8List bytes) {
    if (bytes.length < 2) return 0.0;
    final bd = ByteData.sublistView(bytes);
    final count = bytes.length ~/ 2;
    double sumSq = 0.0;
    for (int i = 0; i < count; i += 4) {
      final s = bd.getInt16(i * 2, Endian.little) / 32768.0;
      sumSq += s * s;
    }
    final rms = math.sqrt(sumSq / math.max(1, count / 4));
    return (rms * 4.0).clamp(0.0, 1.0);
  }

  void _cleanupSession() {
    _setupComplete = false;
    _inputLevel = 0.0;
    _outputLevel = 0.0;
    _currentModelTurnRaw = '';
    _liveTranscript = '';
    _micBuffer.clear();
    _outputDecayTimer?.cancel();
    _clearTranscriptTimer?.cancel();
    _cancelResponseWatchdog();
    _stopPlayback();
    _isMicrophoneLocked = false;
    _micSub?.cancel();
    _micSub = null;
    _recorder.stop().catchError((_) => null);
    _wsSub?.cancel();
    _wsSub = null;
    try {
      _channel?.sink.close();
    } catch (_) {}
    _channel = null;
    arduinoService.stopTalking();
  }

  Future<void> disconnect() async {
    _state = LiveConnectionState.disconnected;
    _errorMessage = null;
    _cleanupSession();
    notifyListeners();
  }

  @override
  void dispose() {
    _cleanupSession();
    _recorder.dispose();
    if (_soloudInitialized) {
      try {
        _soloud.deinit();
      } catch (_) {}
    }
    super.dispose();
  }
}
