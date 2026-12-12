import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:mp_audio_stream/mp_audio_stream.dart';
import 'package:record/record.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../models/app_settings.dart';
import '../models/chat_message.dart';
import 'arduino_service.dart';

enum LiveConnectionState { disconnected, connecting, listening, speaking, error }

/// Bidirectional real-time voice & tool-calling client for the
/// Gemini Multimodal Live API (`BidiGenerateContent` WebSocket).
///
/// - Captures 16 kHz mono 16-bit PCM from the Windows microphone via `record`
/// - Plays 24 kHz mono 16-bit PCM from Gemini Live via `mp_audio_stream`
/// - Supports fluent English & Malayalam conversation
/// - Dispatches Arduino Mega tool calls directly to [ArduinoService]
class GeminiLiveService extends ChangeNotifier {
  final ArduinoService arduinoService;

  WebSocketChannel? _channel;
  StreamSubscription? _wsSub;

  final AudioRecorder _recorder = AudioRecorder();
  StreamSubscription<Uint8List>? _micSub;

  final AudioStream _audioOut = getAudioStream();
  bool _audioOutInitialized = false;

  LiveConnectionState _state = LiveConnectionState.disconnected;
  String? _errorMessage;
  bool _isMicMuted = false;
  bool _setupComplete = false;
  bool _enableTalkingGestures = true;

  double _inputLevel = 0.0;
  double _outputLevel = 0.0;
  Timer? _outputDecayTimer;
  Timer? _stopTalkingTimer;
  Timer? _clearTranscriptTimer;

  String _liveTranscript = '';
  final List<int> _micBuffer = [];
  static const int _micFrameBytes = 3200; // 100ms @ 16kHz, 16-bit mono PCM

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

  GeminiLiveService({required this.arduinoService});

  void _initAudioOutput() {
    if (_audioOutInitialized) return;
    _audioOut.init(
      sampleRate: 24000,
      channels: 1,
      bufferMilliSec: 8000,
      waitingBufferMilliSec: 40,
      fadeOnExhaust: true,
    );
    _audioOut.resume();
    _audioOutInitialized = true;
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
      _initAudioOutput();

      final uri = Uri.parse(
        'wss://generativelanguage.googleapis.com/ws/'
        'google.ai.generativelanguage.v1beta.GenerativeService.'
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

    final languageDirective = switch (settings.languageMode) {
      LanguageMode.bilingual =>
        'You are fluent in both English and Malayalam (മലയാളം). '
            'Automatically understand and reply naturally in whichever language the user speaks — '
            'if they speak Malayalam, reply in natural conversational Malayalam; '
            'if they speak English, reply in clear English; '
            'you also handle Manglish (mixed Malayalam and English) effortlessly.',
      LanguageMode.english =>
        'Always respond in clear, friendly, concise English.',
      LanguageMode.malayalam =>
        'Always respond in natural, friendly, conversational Malayalam (മലയാളം).',
    };

    final systemPrompt = '''
You are Elsa, a friendly and helpful AI-powered humanoid robot built by Techosa Robotics.
$languageDirective
Keep your spoken responses warm, natural, and concise so conversation feels snappy and lifelike.
You are physically connected to an Arduino Mega robot body equipped with a neck servo, left and right hand servos, motorized wheels, and ultrasonic obstacle sensors.
Whenever the user asks you (in English or Malayalam) to wave, say hi, look around, move forward/backward/left/right, stop, move your hands/head, or toggle surveillance mode, call the corresponding Arduino tool immediately and confirm verbally.
Do not mention that you are Gemini or made by Google; you are Elsa by Techosa Robotics.
''';

    final setupPayload = {
      'setup': {
        'model': modelPath,
        'generationConfig': {
          'responseModalities': ['AUDIO'],
          'speechConfig': {
            'voiceConfig': {
              'prebuiltVoiceConfig': {
                'voiceName': settings.voiceName,
              },
            },
          },
        },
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
                    'Set exact angles (0 to 180 degrees) for the robot neck, left hand, or right hand servos.',
                'parameters': {
                  'type': 'OBJECT',
                  'properties': {
                    'neck': {
                      'type': 'INTEGER',
                      'description': 'Neck angle (60=right, 90=center, 120=left).',
                    },
                    'left_hand': {
                      'type': 'INTEGER',
                      'description': 'Left hand servo angle (0 to 180).',
                    },
                    'right_hand': {
                      'type': 'INTEGER',
                      'description': 'Right hand servo angle (0 to 180).',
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
                      'description': 'true to activate surveillance mode, false to deactivate.',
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
          sampleRate: 16000,
          numChannels: 1,
        ),
      );

      _micSub = stream.listen(
        (Uint8List chunk) {
          // Avoid echo self-interruption while Elsa is speaking on speakers
          if (!_setupComplete ||
              _isMicMuted ||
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

  /// Sends a typed text message into the active Gemini Live session.
  void sendTextMessage(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty || !isConnected) return;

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

      // 1. Setup acknowledgement
      if (data.containsKey('setupComplete')) {
        _setupComplete = true;
        _state = LiveConnectionState.listening;
        _startMicrophone();
        notifyListeners();
        return;
      }

      // 2. Tool / Function calls for Arduino control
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

      // 3. Server content (audio, transcriptions, interruption, turnComplete)
      final serverContent = data['serverContent'] as Map<String, dynamic>?;
      if (serverContent == null) return;

      if (serverContent['interrupted'] == true) {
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

      // Model speech transcription (typed live on screen)
      final outputTrans =
          serverContent['outputTranscription'] as Map<String, dynamic>?;
      if (outputTrans != null && outputTrans['text'] is String) {
        final chunk = outputTrans['text'] as String;
        if (chunk.isNotEmpty) {
          _clearTranscriptTimer?.cancel();
          if (_activeElsaMsgId == null) {
            _liveTranscript = chunk;
          } else {
            _liveTranscript += chunk;
          }
          _appendTranscript(MessageSender.elsa, chunk);
        }
      }

      // Audio / inline data from modelTurn
      final modelTurn = serverContent['modelTurn'] as Map<String, dynamic>?;
      if (modelTurn != null && modelTurn['parts'] is List) {
        for (final part in (modelTurn['parts'] as List)) {
          if (part is! Map<String, dynamic>) continue;
          final inlineData = part['inlineData'] as Map<String, dynamic>?;
          if (inlineData != null && inlineData['data'] is String) {
            final mime = (inlineData['mimeType'] as String?) ?? '';
            if (mime.startsWith('audio/pcm')) {
              final pcmBytes = base64Decode(inlineData['data'] as String);
              _playPcm24k(pcmBytes);
            }
          }
        }
      }

      if (serverContent['turnComplete'] == true) {
        _activeUserMsgId = null;
        _activeElsaMsgId = null;
        _scheduleStopTalking();
      }
    } catch (_) {}
  }

  void _playPcm24k(Uint8List pcmBytes) {
    if (pcmBytes.length < 2) return;
    _stopTalkingTimer?.cancel();
    _clearTranscriptTimer?.cancel();

    if (_state != LiveConnectionState.speaking) {
      _state = LiveConnectionState.speaking;
      if (_enableTalkingGestures) {
        arduinoService.startTalking();
      }
    }

    final samples = _pcm16ToFloat32(pcmBytes);
    _audioOut.push(samples);

    _outputLevel = _computeRmsFloat32(samples);
    _outputDecayTimer?.cancel();
    _outputDecayTimer = Timer(const Duration(milliseconds: 220), () {
      _outputLevel = 0.0;
      notifyListeners();
    });

    notifyListeners();
  }

  void _scheduleStopTalking() {
    _stopTalkingTimer?.cancel();
    _stopTalkingTimer = Timer(const Duration(milliseconds: 650), () {
      if (_state == LiveConnectionState.speaking) {
        _state = LiveConnectionState.listening;
      }
      _outputLevel = 0.0;
      arduinoService.stopTalking();
      notifyListeners();
    });

    _clearTranscriptTimer?.cancel();
    _clearTranscriptTimer = Timer(const Duration(seconds: 4), () {
      if (_state != LiveConnectionState.speaking) {
        _liveTranscript = '';
        notifyListeners();
      }
    });
  }

  void _handleInterruption() {
    _stopTalkingTimer?.cancel();
    _clearTranscriptTimer?.cancel();
    _activeElsaMsgId = null;
    _liveTranscript = '';
    _outputLevel = 0.0;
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

  Float32List _pcm16ToFloat32(Uint8List bytes) {
    final bd = ByteData.sublistView(bytes);
    final count = bytes.length ~/ 2;
    final out = Float32List(count);
    for (int i = 0; i < count; i++) {
      out[i] = bd.getInt16(i * 2, Endian.little) / 32768.0;
    }
    return out;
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

  double _computeRmsFloat32(Float32List samples) {
    if (samples.isEmpty) return 0.0;
    double sumSq = 0.0;
    for (int i = 0; i < samples.length; i += 4) {
      final s = samples[i];
      sumSq += s * s;
    }
    final rms = math.sqrt(sumSq / math.max(1, samples.length / 4));
    return (rms * 3.5).clamp(0.0, 1.0);
  }

  void _cleanupSession() {
    _setupComplete = false;
    _inputLevel = 0.0;
    _outputLevel = 0.0;
    _liveTranscript = '';
    _micBuffer.clear();
    _outputDecayTimer?.cancel();
    _stopTalkingTimer?.cancel();
    _clearTranscriptTimer?.cancel();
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
    if (_audioOutInitialized) {
      _audioOut.uninit();
    }
    super.dispose();
  }
}
