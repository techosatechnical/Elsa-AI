import 'package:flutter/material.dart';
import '../../services/arduino_service.dart';

/// Hardware control overlay for the Arduino Mega (`robot_latest.ino`):
/// COM port selection, gestures (Say Hi, Look, Talking), wheel movement D-pad,
/// direct JSON servo sliders (Neck, Left Hand, Right Hand), surveillance toggle,
/// and live Serial TX/RX monitor.
class ArduinoControlPanel extends StatefulWidget {
  final ArduinoService arduino;
  final VoidCallback onClose;

  const ArduinoControlPanel({
    super.key,
    required this.arduino,
    required this.onClose,
  });

  @override
  State<ArduinoControlPanel> createState() => _ArduinoControlPanelState();
}

class _ArduinoControlPanelState extends State<ArduinoControlPanel> {
  late String _selectedPort;
  late double _neckValue;
  late double _leftHandValue;
  late double _rightHandValue;
  final TextEditingController _rawCmdController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _selectedPort = widget.arduino.portName;
    _neckValue = widget.arduino.neckAngle.toDouble();
    _leftHandValue = widget.arduino.leftHandAngle.toDouble();
    _rightHandValue = widget.arduino.rightHandAngle.toDouble();
  }

  @override
  void dispose() {
    _rawCmdController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.arduino,
      builder: (context, _) {
        final arduino = widget.arduino;
        final ports = {...arduino.availablePorts, _selectedPort}.toList()
          ..sort();

        return Container(
          width: 470,
          height: 600,
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: const Color(0xEE0B1120),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.28),
              width: 1.5,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.55),
                blurRadius: 32,
                offset: const Offset(0, 12),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header
              Row(
                children: [
                  const Icon(Icons.memory, color: Color(0xFF38BDF8), size: 22),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      'Arduino Mega Controller',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  _StatusBadge(
                    connected: arduino.isConnected,
                    simulated: arduino.isSimulated,
                    port: arduino.portName,
                  ),
                  const SizedBox(width: 6),
                  IconButton(
                    onPressed: widget.onClose,
                    icon: const Icon(Icons.close, color: Colors.white70, size: 20),
                    tooltip: 'Close',
                  ),
                ],
              ),
              const Divider(color: Colors.white12, height: 18),

              // Serial connection bar
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: ports.contains(_selectedPort)
                          ? _selectedPort
                          : (ports.isNotEmpty ? ports.first : 'COM3'),
                      dropdownColor: const Color(0xFF1E293B),
                      style: const TextStyle(color: Colors.white, fontSize: 13),
                      decoration: InputDecoration(
                        labelText: 'COM Port (9600 baud)',
                        labelStyle: const TextStyle(
                          color: Colors.white60,
                          fontSize: 12,
                        ),
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: const BorderSide(color: Colors.white24),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: const BorderSide(color: Color(0xFF38BDF8)),
                        ),
                      ),
                      items: ports
                          .map(
                            (p) => DropdownMenuItem(value: p, child: Text(p)),
                          )
                          .toList(),
                      onChanged: (val) {
                        if (val != null) setState(() => _selectedPort = val);
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: 'Refresh COM ports',
                    onPressed: () => arduino.refreshPorts(),
                    icon: const Icon(Icons.refresh, color: Colors.white70),
                  ),
                  const SizedBox(width: 4),
                  FilledButton(
                    onPressed: () {
                      if (arduino.isConnected) {
                        arduino.disconnect();
                      } else {
                        arduino.connect(portName: _selectedPort);
                      }
                    },
                    style: FilledButton.styleFrom(
                      backgroundColor: arduino.isConnected
                          ? const Color(0xFFDC2626)
                          : const Color(0xFF16A34A),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                    ),
                    child: Text(arduino.isConnected ? 'Disconnect' : 'Connect'),
                  ),
                ],
              ),
              const SizedBox(height: 14),

              // Body (scrollable controls)
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Quick Gestures
                      const _SectionTitle('GESTURES & MODES'),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          _ActionChipButton(
                            icon: Icons.waving_hand,
                            label: 'Say Hi',
                            onTap: arduino.sayHi,
                          ),
                          _ActionChipButton(
                            icon: Icons.visibility,
                            label: 'Look Around',
                            onTap: arduino.lookAround,
                          ),
                          _ActionChipButton(
                            icon: arduino.isTalking
                                ? Icons.stop_circle_outlined
                                : Icons.record_voice_over,
                            label: arduino.isTalking
                                ? 'Stop Talking'
                                : 'Talk Gesture',
                            active: arduino.isTalking,
                            onTap: () {
                              if (arduino.isTalking) {
                                arduino.stopTalking();
                              } else {
                                arduino.startTalking();
                              }
                            },
                          ),
                          _ActionChipButton(
                            icon: Icons.satellite_alt,
                            label: arduino.surveillanceActive
                                ? 'Surveillance ON'
                                : 'Surveillance OFF',
                            active: arduino.surveillanceActive,
                            onTap: arduino.toggleSurveillanceMode,
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),

                      // Wheel Movement D-Pad
                      const _SectionTitle('WHEEL MOVEMENT'),
                      const SizedBox(height: 8),
                      Center(
                        child: Column(
                          children: [
                            _MoveButton(
                              icon: Icons.arrow_upward,
                              tooltip: 'Move Forward',
                              onTap: arduino.moveForward,
                            ),
                            const SizedBox(height: 6),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                _MoveButton(
                                  icon: Icons.arrow_back,
                                  tooltip: 'Turn Left',
                                  onTap: arduino.moveLeft,
                                ),
                                const SizedBox(width: 8),
                                _MoveButton(
                                  icon: Icons.stop_rounded,
                                  tooltip: 'STOP',
                                  color: const Color(0xFFDC2626),
                                  onTap: arduino.stopMovement,
                                ),
                                const SizedBox(width: 8),
                                _MoveButton(
                                  icon: Icons.arrow_forward,
                                  tooltip: 'Turn Right',
                                  onTap: arduino.moveRight,
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            _MoveButton(
                              icon: Icons.arrow_downward,
                              tooltip: 'Move Backward',
                              onTap: arduino.moveBackward,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),

                      // Direct JSON Servo Sliders
                      Row(
                        children: [
                          const Expanded(child: _SectionTitle('SERVO ANGLES (JSON)')),
                          TextButton(
                            onPressed: () {
                              setState(() {
                                _neckValue = 90;
                                _leftHandValue = 0;
                                _rightHandValue = 70;
                              });
                              arduino.resetServos();
                            },
                            child: const Text(
                              'Reset',
                              style: TextStyle(fontSize: 12),
                            ),
                          ),
                        ],
                      ),
                      _ServoSlider(
                        label: 'Neck (Pin 12)',
                        value: _neckValue,
                        onChanged: (v) => setState(() => _neckValue = v),
                        onChangeEnd: (v) => arduino.setServos(neck: v.round()),
                      ),
                      _ServoSlider(
                        label: 'Left Hand (Pin 11)',
                        value: _leftHandValue,
                        onChanged: (v) => setState(() => _leftHandValue = v),
                        onChangeEnd: (v) =>
                            arduino.setServos(leftHand: v.round()),
                      ),
                      _ServoSlider(
                        label: 'Right Hand (Pin 13)',
                        value: _rightHandValue,
                        onChanged: (v) => setState(() => _rightHandValue = v),
                        onChangeEnd: (v) =>
                            arduino.setServos(rightHand: v.round()),
                      ),
                      const SizedBox(height: 14),

                      // Serial Monitor
                      Row(
                        children: [
                          const Expanded(child: _SectionTitle('SERIAL LOG')),
                          TextButton(
                            onPressed: arduino.clearLogs,
                            child: const Text(
                              'Clear',
                              style: TextStyle(fontSize: 12),
                            ),
                          ),
                        ],
                      ),
                      Container(
                        height: 110,
                        width: double.infinity,
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.55),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.white12),
                        ),
                        child: arduino.logs.isEmpty
                            ? const Text(
                                'No serial traffic yet.',
                                style: TextStyle(
                                  color: Colors.white38,
                                  fontSize: 11.5,
                                  fontFamily: 'Consolas',
                                ),
                              )
                            : ListView.builder(
                                reverse: true,
                                itemCount: arduino.logs.length,
                                itemBuilder: (context, index) {
                                  final entry = arduino
                                      .logs[arduino.logs.length - 1 - index];
                                  final color = switch (entry.direction) {
                                    'TX' => const Color(0xFF38BDF8),
                                    'RX' => const Color(0xFF4ADE80),
                                    _ => const Color(0xFFFBBF24),
                                  };
                                  return Text(
                                    '[${entry.direction}] ${entry.message}',
                                    style: TextStyle(
                                      color: color,
                                      fontSize: 11.5,
                                      fontFamily: 'Consolas',
                                    ),
                                  );
                                },
                              ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _rawCmdController,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12.5,
                                fontFamily: 'Consolas',
                              ),
                              onSubmitted: (v) {
                                arduino.sendRawCommand(v);
                                _rawCmdController.clear();
                              },
                              decoration: InputDecoration(
                                hintText: 'Raw command (e.g. sayhi or {"servo":90})',
                                hintStyle: const TextStyle(
                                  color: Colors.white38,
                                  fontSize: 12,
                                ),
                                isDense: true,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 8,
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(8),
                                  borderSide:
                                      const BorderSide(color: Colors.white24),
                                ),
                                focusedBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(8),
                                  borderSide: const BorderSide(
                                    color: Color(0xFF38BDF8),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          FilledButton(
                            onPressed: () {
                              arduino.sendRawCommand(_rawCmdController.text);
                              _rawCmdController.clear();
                            },
                            child: const Text('Send'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _StatusBadge extends StatelessWidget {
  final bool connected;
  final bool simulated;
  final String port;

  const _StatusBadge({
    required this.connected,
    required this.simulated,
    required this.port,
  });

  @override
  Widget build(BuildContext context) {
    final color = connected
        ? const Color(0xFF22C55E)
        : simulated
            ? const Color(0xFFF59E0B)
            : const Color(0xFFEF4444);
    final label = connected
        ? port
        : simulated
            ? 'SIMULATED'
            : 'OFFLINE';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.65)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 11,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  final String title;
  const _SectionTitle(this.title);

  @override
  Widget build(BuildContext context) {
    return Text(
      title,
      style: const TextStyle(
        color: Colors.white54,
        fontSize: 11,
        fontWeight: FontWeight.w700,
        letterSpacing: 1.1,
      ),
    );
  }
}

class _ActionChipButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;

  const _ActionChipButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
  });

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
      onPressed: onTap,
      icon: Icon(icon, size: 16),
      label: Text(label, style: const TextStyle(fontSize: 12.5)),
      style: OutlinedButton.styleFrom(
        foregroundColor: active ? Colors.white : Colors.white70,
        backgroundColor: active
            ? const Color(0xFF15803D)
            : Colors.white.withValues(alpha: 0.06),
        side: BorderSide(
          color: active ? const Color(0xFF22C55E) : Colors.white24,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      ),
    );
  }
}

class _MoveButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final Color? color;

  const _MoveButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: color ?? Colors.white.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: SizedBox(
            width: 52,
            height: 44,
            child: Icon(icon, color: Colors.white, size: 22),
          ),
        ),
      ),
    );
  }
}

class _ServoSlider extends StatelessWidget {
  final String label;
  final double value;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;

  const _ServoSlider({
    required this.label,
    required this.value,
    required this.onChanged,
    required this.onChangeEnd,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(
          width: 128,
          child: Text(
            label,
            style: const TextStyle(color: Colors.white70, fontSize: 12.5),
          ),
        ),
        Expanded(
          child: Slider(
            value: value,
            min: 0,
            max: 180,
            divisions: 36,
            activeColor: const Color(0xFF38BDF8),
            onChanged: onChanged,
            onChangeEnd: onChangeEnd,
          ),
        ),
        SizedBox(
          width: 38,
          child: Text(
            '${value.round()}°',
            textAlign: TextAlign.right,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontFamily: 'Consolas',
            ),
          ),
        ),
      ],
    );
  }
}
