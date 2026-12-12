import 'package:flutter_test/flutter_test.dart';
import 'package:elsa3/models/app_settings.dart';

void main() {
  test('AppSettings defaults match Arduino Mega & Gemini Live config', () {
    const settings = AppSettings();
    expect(settings.comPort, 'COM3');
    expect(settings.baudRate, 9600);
    expect(settings.languageMode, LanguageMode.bilingual);
    expect(settings.voiceName, 'Kore');
  });
}
