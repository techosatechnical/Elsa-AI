import 'package:flutter/material.dart';
import '../../models/app_settings.dart';

class SettingsDialog extends StatefulWidget {
  final AppSettings initialSettings;
  final List<String> availablePorts;

  const SettingsDialog({
    super.key,
    required this.initialSettings,
    required this.availablePorts,
  });

  @override
  State<SettingsDialog> createState() => _SettingsDialogState();
}

class _SettingsDialogState extends State<SettingsDialog> {
  late final TextEditingController _modelCtrl;
  late final TextEditingController _comPortCtrl;
  late String _voiceName;
  late LanguageMode _languageMode;
  late bool _enableTalkingGestures;

  @override
  void initState() {
    super.initState();
    _modelCtrl = TextEditingController(text: widget.initialSettings.modelName);
    _comPortCtrl = TextEditingController(text: widget.initialSettings.comPort);
    _voiceName = widget.initialSettings.voiceName;
    _languageMode = widget.initialSettings.languageMode;
    _enableTalkingGestures = widget.initialSettings.enableTalkingGestures;
  }

  @override
  void dispose() {
    _modelCtrl.dispose();
    _comPortCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: const Color(0xFF0F172A),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: Colors.white.withValues(alpha: 0.2)),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 500),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(Icons.tune, color: Color(0xFF38BDF8)),
                    SizedBox(width: 10),
                    Text(
                      'Elsa 3.0 Settings',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 19,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),

                // Gemini Live Model
                TextField(
                  controller: _modelCtrl,
                  style: const TextStyle(color: Colors.white, fontSize: 13.5),
                  decoration: const InputDecoration(
                    labelText: 'Gemini Live Audio Model',
                    labelStyle: TextStyle(color: Colors.white70),
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 14),

                // Voice & Language row
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        initialValue:
                            AppSettings.availableVoices.contains(_voiceName)
                                ? _voiceName
                                : AppSettings.defaultVoice,
                        dropdownColor: const Color(0xFF1E293B),
                        style: const TextStyle(color: Colors.white),
                        decoration: const InputDecoration(
                          labelText: 'Voice',
                          labelStyle: TextStyle(color: Colors.white70),
                          border: OutlineInputBorder(),
                        ),
                        items: AppSettings.availableVoices
                            .map(
                              (v) => DropdownMenuItem(value: v, child: Text(v)),
                            )
                            .toList(),
                        onChanged: (v) {
                          if (v != null) setState(() => _voiceName = v);
                        },
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: DropdownButtonFormField<LanguageMode>(
                        initialValue: _languageMode,
                        dropdownColor: const Color(0xFF1E293B),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Language',
                          labelStyle: TextStyle(color: Colors.white70),
                          border: OutlineInputBorder(),
                        ),
                        items: LanguageMode.values
                            .map(
                              (m) => DropdownMenuItem(
                                value: m,
                                child: Text(m.label),
                              ),
                            )
                            .toList(),
                        onChanged: (v) {
                          if (v != null) setState(() => _languageMode = v);
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),

                // Arduino COM Port
                TextField(
                  controller: _comPortCtrl,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    labelText: 'Arduino Mega COM Port (9600 baud)',
                    helperText: widget.availablePorts.isEmpty
                        ? 'No active COM ports detected right now'
                        : 'Detected: ${widget.availablePorts.join(", ")}',
                    helperStyle: const TextStyle(color: Colors.white54),
                    labelStyle: const TextStyle(color: Colors.white70),
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),

                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    'Animate hand gestures while speaking',
                    style: TextStyle(color: Colors.white, fontSize: 14),
                  ),
                  subtitle: const Text(
                    'Sends "Talking" / "stop Talking" to Arduino Mega',
                    style: TextStyle(color: Colors.white54, fontSize: 12),
                  ),
                  value: _enableTalkingGestures,
                  onChanged: (v) => setState(() => _enableTalkingGestures = v),
                ),
                const SizedBox(height: 18),

                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('Cancel'),
                    ),
                    const SizedBox(width: 10),
                    FilledButton(
                      onPressed: () {
                        final updated = widget.initialSettings.copyWith(
                          modelName: _modelCtrl.text.trim().isEmpty
                              ? AppSettings.defaultModel
                              : _modelCtrl.text.trim(),
                          voiceName: _voiceName,
                          languageMode: _languageMode,
                          comPort: _comPortCtrl.text.trim().isEmpty
                              ? AppSettings.defaultComPort
                              : _comPortCtrl.text.trim(),
                          enableTalkingGestures: _enableTalkingGestures,
                        );
                        Navigator.of(context).pop(updated);
                      },
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF0284C7),
                      ),
                      child: const Text('Save & Apply'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
