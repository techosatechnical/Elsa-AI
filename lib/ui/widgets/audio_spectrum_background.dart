import 'dart:math' as math;
import 'package:flutter/material.dart';

/// Native real-time audio spectrum background matching Old-Elsa's dark
/// `audio_spectrum.mp4` aesthetic, dynamically reacting to live mic & Elsa audio.
class AudioSpectrumBackground extends StatefulWidget {
  final double inputLevel;
  final double outputLevel;
  final bool isListening;
  final bool isSpeaking;

  const AudioSpectrumBackground({
    super.key,
    required this.inputLevel,
    required this.outputLevel,
    required this.isListening,
    required this.isSpeaking,
  });

  @override
  State<AudioSpectrumBackground> createState() =>
      _AudioSpectrumBackgroundState();
}

class _AudioSpectrumBackgroundState extends State<AudioSpectrumBackground>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  double _smoothedEnergy = 0.08;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 12),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final targetEnergy = widget.isSpeaking
        ? (0.28 + widget.outputLevel * 0.72).clamp(0.22, 1.0)
        : widget.isListening
            ? (0.14 + widget.inputLevel * 0.65).clamp(0.12, 0.9)
            : 0.08;

    _smoothedEnergy = _smoothedEnergy * 0.82 + targetEnergy * 0.18;

    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        return CustomPaint(
          painter: _SpectrumPainter(
            phase: _controller.value * 2 * math.pi,
            energy: _smoothedEnergy,
            isSpeaking: widget.isSpeaking,
            isListening: widget.isListening,
          ),
          size: Size.infinite,
        );
      },
    );
  }
}

class _SpectrumPainter extends CustomPainter {
  final double phase;
  final double energy;
  final bool isSpeaking;
  final bool isListening;

  _SpectrumPainter({
    required this.phase,
    required this.energy,
    required this.isSpeaking,
    required this.isListening,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;

    // Deep cosmic dark gradient background
    final bgPaint = Paint()
      ..shader = const RadialGradient(
        center: Alignment(0.0, 0.0),
        radius: 1.15,
        colors: [
          Color(0xFF0A1228),
          Color(0xFF050814),
          Color(0xFF020308),
        ],
      ).createShader(rect);
    canvas.drawRect(rect, bgPaint);

    // Subtle glowing aura behind center heading
    final auraColor = isSpeaking
        ? const Color(0xFF00E5FF)
        : isListening
            ? const Color(0xFF22C55E)
            : const Color(0xFF6366F1);

    final auraPaint = Paint()
      ..shader = RadialGradient(
        center: Alignment.center,
        radius: 0.45 + energy * 0.2,
        colors: [
          auraColor.withValues(alpha: 0.16 + energy * 0.16),
          auraColor.withValues(alpha: 0.0),
        ],
      ).createShader(rect);
    canvas.drawRect(rect, auraPaint);

    final centerY = size.height * 0.52;

    // Draw layered fluid spectrum waves across the screen
    final waveConfigs = [
      (
        color: const Color(0xFF00F0FF),
        freq: 2.2,
        speed: 1.0,
        ampScale: 1.0,
        stroke: 2.4,
        alpha: 0.72,
      ),
      (
        color: const Color(0xFF7C3AED),
        freq: 3.1,
        speed: -1.4,
        ampScale: 0.85,
        stroke: 2.0,
        alpha: 0.60,
      ),
      (
        color: const Color(0xFF3B82F6),
        freq: 1.7,
        speed: 0.7,
        ampScale: 1.15,
        stroke: 1.8,
        alpha: 0.50,
      ),
      (
        color: const Color(0xFFEC4899),
        freq: 4.0,
        speed: 1.8,
        ampScale: 0.65,
        stroke: 1.4,
        alpha: 0.42,
      ),
      (
        color: const Color(0xFF10B981),
        freq: 2.6,
        speed: -0.9,
        ampScale: 0.75,
        stroke: 1.5,
        alpha: isListening ? 0.55 : 0.25,
      ),
    ];

    for (int w = 0; w < waveConfigs.length; w++) {
      final cfg = waveConfigs[w];
      final path = Path();
      final maxAmp = size.height * 0.24 * energy * cfg.ampScale;
      const steps = 140;

      for (int i = 0; i <= steps; i++) {
        final t = i / steps;
        final x = t * size.width;
        // Bell envelope so waves taper gracefully at left/right edges
        final envelope = math.sin(t * math.pi);
        final shapedEnv = envelope * envelope;
        final yOffset = math.sin(t * math.pi * 2 * cfg.freq + phase * cfg.speed + w) *
                maxAmp *
                shapedEnv +
            math.cos(t * math.pi * 2 * (cfg.freq * 0.5) - phase * cfg.speed * 1.3) *
                (maxAmp * 0.35) *
                shapedEnv;

        final y = centerY + yOffset;
        if (i == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }

      // Soft glow stroke
      final glowPaint = Paint()
        ..color = cfg.color.withValues(alpha: cfg.alpha * 0.35)
        ..style = PaintingStyle.stroke
        ..strokeWidth = cfg.stroke * 4.5
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 12);
      canvas.drawPath(path, glowPaint);

      // Crisp core stroke
      final corePaint = Paint()
        ..color = cfg.color.withValues(alpha: cfg.alpha)
        ..style = PaintingStyle.stroke
        ..strokeWidth = cfg.stroke;
      canvas.drawPath(path, corePaint);
    }

    // Draw subtle vertical equalizer bars along the bottom-center
    const barCount = 48;
    final barSpacing = (size.width * 0.56) / barCount;
    final startX = size.width * 0.22;
    final baseY = size.height * 0.88;

    for (int i = 0; i < barCount; i++) {
      final norm = i / (barCount - 1);
      final env = math.sin(norm * math.pi);
      final wave = (math.sin(norm * 10 + phase * 3) + 1) * 0.5;
      final barHeight = (6.0 + wave * 58.0 * energy) * env;
      final barX = startX + i * barSpacing;

      final barPaint = Paint()
        ..color = Color.lerp(
          const Color(0xFF00E5FF),
          const Color(0xFF8B5CF6),
          norm,
        )!
            .withValues(alpha: 0.25 + energy * 0.45)
        ..strokeWidth = 3.2
        ..strokeCap = StrokeCap.round;

      canvas.drawLine(
        Offset(barX, baseY - barHeight),
        Offset(barX, baseY + barHeight * 0.35),
        barPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _SpectrumPainter oldDelegate) => true;
}
