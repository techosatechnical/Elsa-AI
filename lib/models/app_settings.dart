import 'package:shared_preferences/shared_preferences.dart';

enum LanguageMode {
  bilingual('English & Malayalam (Auto)', 'auto'),
  english('English Only', 'en'),
  malayalam('Malayalam (മലയാളം)', 'ml');

  final String label;
  final String code;
  const LanguageMode(this.label, this.code);

  static LanguageMode fromCode(String? code) {
    return LanguageMode.values.firstWhere(
      (e) => e.code == code,
      orElse: () => LanguageMode.bilingual,
    );
  }
}

class AppSettings {
  /// Passed at compile/run time via:
  /// `flutter run -d windows --dart-define=GEMINI_API_KEY=your_key`
  /// `flutter build windows --release --dart-define=GEMINI_API_KEY=your_key`
  static const String geminiApiKey = String.fromEnvironment('GEMINI_API_KEY');
  static bool get hasApiKey => geminiApiKey.trim().isNotEmpty;

  static const String defaultModel =
      'models/gemini-3.1-flash-live-preview';
  static const String defaultVoice = 'Kore';
  static const String defaultComPort = String.fromEnvironment(
    'ARDUINO_COM_PORT',
    defaultValue: 'COM3',
  );
  static const int defaultBaudRate = 9600;

  static const List<String> availableVoices = [
    'Kore',
    'Aoede',
    'Puck',
    'Charon',
    'Fenrir',
    'Leda',
    'Orus',
    'Zephyr',
  ];

  final String modelName;
  final String voiceName;
  final LanguageMode languageMode;
  final String comPort;
  final int baudRate;
  final bool enableTalkingGestures;

  const AppSettings({
    this.modelName = defaultModel,
    this.voiceName = defaultVoice,
    this.languageMode = LanguageMode.bilingual,
    this.comPort = defaultComPort,
    this.baudRate = defaultBaudRate,
    this.enableTalkingGestures = true,
  });

  AppSettings copyWith({
    String? modelName,
    String? voiceName,
    LanguageMode? languageMode,
    String? comPort,
    int? baudRate,
    bool? enableTalkingGestures,
  }) {
    return AppSettings(
      modelName: modelName ?? this.modelName,
      voiceName: voiceName ?? this.voiceName,
      languageMode: languageMode ?? this.languageMode,
      comPort: comPort ?? this.comPort,
      baudRate: baudRate ?? this.baudRate,
      enableTalkingGestures:
          enableTalkingGestures ?? this.enableTalkingGestures,
    );
  }

  static Future<AppSettings> load() async {
    final prefs = await SharedPreferences.getInstance();
    final savedPort = prefs.getString('arduino_com_port');
    // Migrate legacy COM5 default to COM3
    final effectivePort =
        (savedPort == null || savedPort.isEmpty || savedPort == 'COM5')
            ? defaultComPort
            : savedPort;
    final savedModel = prefs.getString('gemini_model_name');
    final effectiveModel = (savedModel == null ||
            savedModel.isEmpty ||
            savedModel.contains('gemini-2.5-flash-native-audio'))
        ? defaultModel
        : savedModel;
    return AppSettings(
      modelName: effectiveModel,
      voiceName: prefs.getString('gemini_voice_name') ?? defaultVoice,
      languageMode: LanguageMode.fromCode(prefs.getString('language_mode')),
      comPort: effectivePort,
      baudRate: prefs.getInt('arduino_baud_rate') ?? defaultBaudRate,
      enableTalkingGestures: prefs.getBool('enable_talking_gestures') ?? true,
    );
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('gemini_model_name', modelName.trim());
    await prefs.setString('gemini_voice_name', voiceName);
    await prefs.setString('language_mode', languageMode.code);
    await prefs.setString('arduino_com_port', comPort);
    await prefs.setInt('arduino_baud_rate', baudRate);
    await prefs.setBool('enable_talking_gestures', enableTalkingGestures);
  }
}
