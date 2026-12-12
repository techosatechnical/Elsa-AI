import 'dart:io';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:window_manager/window_manager.dart';

import '../models/app_settings.dart';
import '../services/arduino_service.dart';
import '../services/gemini_live_service.dart';
import 'kiosk_exit_screen.dart';
import 'widgets/audio_spectrum_background.dart';
import 'widgets/dock_button.dart';
import 'widgets/wifi_status_widget.dart';

/// Minimal Elsa 3.0 Kiosk interface:
/// - Fullscreen kiosk mode with dark reactive audio spectrum background
/// - Top-right utility bar: Wi-Fi, Remote On/Off, Exit Kiosk PIN, Power
/// - Center heading: "Hi 👋, I am Elsa" (or live-typed speech text in smaller font)
/// - Bottom-center primary Mic button
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  late final ArduinoService _arduino;
  late final GeminiLiveService _geminiLive;
  AppSettings _settings = const AppSettings();
  bool _isFullScreen = true;

  @override
  void initState() {
    super.initState();
    _arduino = ArduinoService();
    _geminiLive = GeminiLiveService(arduinoService: _arduino);
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    final loaded = await AppSettings.load();
    if (!mounted) return;
    setState(() => _settings = loaded);
    await _arduino.connect(
      portName: loaded.comPort,
      baudRate: loaded.baudRate,
    );
  }

  @override
  void dispose() {
    _geminiLive.dispose();
    _arduino.dispose();
    super.dispose();
  }

  Future<void> _toggleFullScreen() async {
    final next = !_isFullScreen;
    await windowManager.setFullScreen(next);
    if (mounted) {
      setState(() => _isFullScreen = next);
    }
  }

  Future<void> _toggleLiveAudio() async {
    if (_geminiLive.isConnected || _geminiLive.isConnecting) {
      await _geminiLive.disconnect();
    } else {
      await _geminiLive.connect(_settings);
    }
  }

  void _openKioskExitPin() {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const KioskExitScreen()),
    );
  }

  void _showPowerDialog() {
    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss',
      barrierColor: Colors.black.withValues(alpha: 0.6),
      transitionDuration: const Duration(milliseconds: 250),
      pageBuilder: (context, animation, secondaryAnimation) {
        return Center(
          child: Container(
            width: 340,
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: const Color(0xFF0F172A),
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: Colors.white.withValues(alpha: 0.2)),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.5),
                  blurRadius: 28,
                  offset: const Offset(0, 12),
                ),
              ],
            ),
            child: Material(
              color: Colors.transparent,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEF4444).withValues(alpha: 0.16),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.power_settings_new_rounded,
                      color: Color(0xFFEF4444),
                      size: 32,
                    ),
                  ),
                  const SizedBox(height: 18),
                  const Text(
                    'Shut Down Elsa',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Choose Restart or Shut Down to power off the kiosk.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 13.5, color: Colors.white60),
                  ),
                  const SizedBox(height: 24),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () {
                            Navigator.of(context).pop();
                            Process.run('shutdown', ['/r', '/t', '0']);
                          },
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.white,
                            side: const BorderSide(color: Colors.white24),
                            padding: const EdgeInsets.symmetric(vertical: 13),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          child: const Text(
                            'Restart',
                            style: TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: ElevatedButton(
                          onPressed: () {
                            Navigator.of(context).pop();
                            Process.run('shutdown', ['/s', '/t', '0']);
                          },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFFEF4444),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 13),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          child: const Text(
                            'Shut Down',
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        return FadeTransition(
          opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
          child: ScaleTransition(
            scale: CurvedAnimation(
              parent: animation,
              curve: Curves.easeOutBack,
            ),
            child: child,
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: ListenableBuilder(
        listenable: Listenable.merge([_geminiLive, _arduino]),
        builder: (context, _) {
          final isLive = _geminiLive.isConnected;
          final isSpeaking = _geminiLive.isSpeaking;
          final liveText = _geminiLive.liveTranscript.trim();
          final hasError = _geminiLive.state == LiveConnectionState.error &&
              (_geminiLive.errorMessage?.isNotEmpty ?? false);

          return Stack(
            children: [
              // 1. Fullscreen reactive audio spectrum background
              Positioned.fill(
                child: AudioSpectrumBackground(
                  inputLevel: _geminiLive.inputLevel,
                  outputLevel: _geminiLive.outputLevel,
                  isListening: isLive && !_geminiLive.isMicMuted,
                  isSpeaking: isSpeaking,
                ),
              ),

              // 2. Top-right Kiosk Utilities: Wi-Fi, Remote, Exit Kiosk (PIN), Power
              Positioned(
                top: 20,
                right: 24,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const WifiStatusWidget(),
                    const SizedBox(width: 10),
                    Tooltip(
                      message: _arduino.remoteModeActive
                          ? 'Remote Off'
                          : 'Remote On',
                      child: Material(
                        color: Colors.transparent,
                        child: InkWell(
                          onTap: _arduino.toggleRemoteMode,
                          borderRadius: BorderRadius.circular(18),
                          child: Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: _arduino.remoteModeActive
                                  ? const Color(0xFF15803D)
                                      .withValues(alpha: 0.35)
                                  : Colors.black.withValues(alpha: 0.45),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: _arduino.remoteModeActive
                                    ? const Color(0xFF22C55E)
                                    : Colors.white.withValues(alpha: 0.25),
                              ),
                            ),
                            child: Icon(
                              Icons.sports_esports,
                              size: 16,
                              color: _arduino.remoteModeActive
                                  ? const Color(0xFF4ADE80)
                                  : Colors.white70,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Tooltip(
                      message: 'Exit Kiosk (PIN)',
                      child: Material(
                        color: Colors.transparent,
                        child: InkWell(
                          onTap: _openKioskExitPin,
                          borderRadius: BorderRadius.circular(18),
                          child: Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.45),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.25),
                              ),
                            ),
                            child: const Icon(
                              Icons.lock_outline_rounded,
                              size: 16,
                              color: Colors.white70,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Tooltip(
                      message: 'Shut Down / Restart',
                      child: Material(
                        color: Colors.transparent,
                        child: InkWell(
                          onTap: _showPowerDialog,
                          borderRadius: BorderRadius.circular(18),
                          child: Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: const Color(0xFFEF4444)
                                  .withValues(alpha: 0.18),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: const Color(0xFFEF4444)
                                    .withValues(alpha: 0.5),
                              ),
                            ),
                            child: const Icon(
                              Icons.power_settings_new_rounded,
                              size: 16,
                              color: Color(0xFFFCA5A5),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              // 3. Center area: "Hi 👋, I am Elsa" OR Elsa's live-typed speech
              Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 64),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AnimatedSwitcher(
                        duration: const Duration(milliseconds: 250),
                        child: liveText.isNotEmpty
                            ? ConstrainedBox(
                                key: const ValueKey('live_transcript'),
                                constraints: const BoxConstraints(
                                  maxWidth: 820,
                                  maxHeight: 280,
                                ),
                                child: SingleChildScrollView(
                                  physics: const BouncingScrollPhysics(),
                                  child: Text(
                                    liveText,
                                    textAlign: TextAlign.center,
                                    style: GoogleFonts.poppins(
                                      fontSize: 24,
                                      fontWeight: FontWeight.w300,
                                      color: Colors.white,
                                      height: 1.5,
                                    ),
                                  ),
                                ),
                              )
                            : Row(
                                key: const ValueKey('idle_heading'),
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    'Hi ',
                                    style: GoogleFonts.poppins(
                                      fontSize: 60,
                                      fontWeight: FontWeight.w200,
                                      color: Colors.white,
                                    ),
                                  ),
                                  MouseRegion(
                                    cursor: SystemMouseCursors.click,
                                    child: GestureDetector(
                                      onTap: _toggleFullScreen,
                                      child: const Text(
                                        '👋',
                                        style: TextStyle(fontSize: 54),
                                      ),
                                    ),
                                  ),
                                  Text(
                                    ', I am Elsa',
                                    style: GoogleFonts.poppins(
                                      fontSize: 60,
                                      fontWeight: FontWeight.w200,
                                      color: Colors.white,
                                    ),
                                  ),
                                ],
                              ),
                      ),
                      if (hasError) ...[
                        const SizedBox(height: 16),
                        Text(
                          'ELSA AI is unavailable right now. Please try again after some time.',
                          textAlign: TextAlign.center,
                          style: GoogleFonts.poppins(
                            fontSize: 15,
                            fontWeight: FontWeight.w300,
                            color: Colors.white70,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),

              // 4. Primary Action — Bottom-center individual Mic On/Off button
              Positioned(
                left: 0,
                right: 0,
                bottom: 44,
                child: Center(
                  child: DockButton(
                    icon: isLive ? Icons.mic : Icons.mic_off,
                    tooltip: isLive ? 'Mic Off' : 'Mic On',
                    isActive: isLive,
                    activePingColor: isSpeaking
                        ? const Color(0xFF00E5FF)
                        : const Color(0xFF15803D),
                    onTap: _toggleLiveAudio,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
