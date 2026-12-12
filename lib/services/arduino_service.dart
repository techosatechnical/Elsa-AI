import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:serial_port_win32/serial_port_win32.dart';

class SerialLogEntry {
  final DateTime time;
  final String direction; // 'TX', 'RX', 'SYS'
  final String message;

  SerialLogEntry({
    required this.direction,
    required this.message,
    DateTime? time,
  }) : time = time ?? DateTime.now();
}

/// Manages Windows COM serial communication with the Arduino Mega
/// running `Arduino Mega Code/robot_latest.ino` at 9600 baud.
///
/// Supported protocol commands (newline-terminated):
/// - `sayhi`
/// - `Talking` / `stop Talking`
/// - `look`
/// - `move_forward`, `move_backward`, `move_left`, `move_right`, `stop`
/// - `surveillance_on`, `surveillance_off`
/// - JSON servo control: `{"servo": 90, "left_hand": 0, "right_hand": 70}`
class ArduinoService extends ChangeNotifier {
  SerialPort? _port;
  bool _isConnected = false;
  bool _isSimulated = false;
  String _portName = 'COM3';
  int _baudRate = 9600;
  bool _isTalking = false;
  bool _surveillanceActive = false;
  bool _remoteModeActive = false;

  int _neckAngle = 90;
  int _leftHandAngle = 0;
  int _rightHandAngle = 70;

  List<String> _availablePorts = [];
  final List<SerialLogEntry> _logs = [];
  Timer? _readTimer;
  bool _isReading = false;
  Future<void> _writeChain = Future.value();
  String _rxBuffer = '';

  bool get isConnected => _isConnected;
  bool get isSimulated => _isSimulated;
  String get portName => _portName;
  int get baudRate => _baudRate;
  bool get isTalking => _isTalking;
  bool get surveillanceActive => _surveillanceActive;
  bool get remoteModeActive => _remoteModeActive;
  int get neckAngle => _neckAngle;
  int get leftHandAngle => _leftHandAngle;
  int get rightHandAngle => _rightHandAngle;
  List<String> get availablePorts => List.unmodifiable(_availablePorts);
  List<SerialLogEntry> get logs => List.unmodifiable(_logs);

  ArduinoService() {
    refreshPorts();
  }

  void _addLog(String direction, String message) {
    _logs.add(SerialLogEntry(direction: direction, message: message));
    if (_logs.length > 200) {
      _logs.removeAt(0);
    }
    notifyListeners();
  }

  void clearLogs() {
    _logs.clear();
    notifyListeners();
  }

  List<String> refreshPorts() {
    try {
      _availablePorts = SerialPort.getAvailablePorts();
    } catch (e) {
      _availablePorts = [];
      _addLog('SYS', 'Error scanning COM ports: $e');
    }
    notifyListeners();
    return _availablePorts;
  }

  /// Connects to the Arduino Mega on [portName] at [baudRate] (default COM5 @ 9600).
  /// Falls back to simulated mode if the hardware port cannot be opened,
  /// matching Old-Elsa's `FakeArduino` behavior.
  Future<bool> connect({String? portName, int baudRate = 9600}) async {
    await disconnect(silent: true);

    _portName = (portName ?? _portName).trim();
    _baudRate = baudRate;
    refreshPorts();

    // Auto-select COM3 if the requested port is unavailable but COM3 is present
    if (!_availablePorts.contains(_portName) &&
        _availablePorts.contains('COM3')) {
      _portName = 'COM3';
    }

    if (_portName.isEmpty || !_availablePorts.contains(_portName)) {
      _isConnected = false;
      _isSimulated = true;
      _addLog(
        'SYS',
        'Port $_portName not found (available: ${_availablePorts.isEmpty ? "none" : _availablePorts.join(", ")}) — running in Simulated mode.',
      );
      notifyListeners();
      return false;
    }

    try {
      final port = SerialPort(
        _portName,
        BaudRate: _baudRate,
        openNow: false,
      );
      port.openWithSettings(BaudRate: _baudRate);

      _port = port;
      _isConnected = true;
      _isSimulated = false;
      _addLog('SYS', 'Connected to Arduino Mega on $_portName @ $_baudRate baud');
      _startReadingLoop();

      // Wait for Arduino Mega auto-reset after serial open, then boot wave
      Future.delayed(const Duration(milliseconds: 2200), () {
        if (_isConnected) {
          sayHi();
        }
      });

      notifyListeners();
      return true;
    } catch (e) {
      _port = null;
      _isConnected = false;
      _isSimulated = true;
      _addLog(
        'SYS',
        'Could not open $_portName ($e). Close Arduino IDE/Serial Monitor if open. Using Simulated mode.',
      );
      notifyListeners();
      return false;
    }
  }

  void _startReadingLoop() {
    _readTimer?.cancel();
    _isReading = false;
    _readTimer = Timer.periodic(const Duration(milliseconds: 150), (_) async {
      final port = _port;
      if (port == null || !_isConnected || _isReading) return;
      _isReading = true;
      try {
        if (!port.isOpened) {
          await disconnect();
          return;
        }
        final bytes = await port.readBytes(
          128,
          timeout: const Duration(milliseconds: 40),
        );
        if (bytes.isNotEmpty) {
          _rxBuffer += utf8.decode(bytes, allowMalformed: true);
          while (_rxBuffer.contains('\n')) {
            final idx = _rxBuffer.indexOf('\n');
            final line = _rxBuffer.substring(0, idx).trim();
            _rxBuffer = _rxBuffer.substring(idx + 1);
            if (line.isNotEmpty) {
              _addLog('RX', line);
            }
          }
        }
      } catch (e) {
        if (_isConnected) {
          _addLog('SYS', 'Serial read error: $e');
          await disconnect();
        }
      } finally {
        _isReading = false;
      }
    });
  }

  Future<void> disconnect({bool silent = false}) async {
    _readTimer?.cancel();
    _readTimer = null;

    if (_isTalking && _isConnected) {
      await _writeRaw('stop Talking');
      _isTalking = false;
    }

    if (_port != null) {
      try {
        _port!.close();
      } catch (_) {}
      _port = null;
    }

    final wasConnected = _isConnected;
    _isConnected = false;
    _surveillanceActive = false;
    _remoteModeActive = false;
    if (!silent && wasConnected) {
      _addLog('SYS', 'Disconnected from $_portName');
    }
    notifyListeners();
  }

  Future<bool> _writeRaw(String command) {
    final completer = Completer<bool>();
    _writeChain = _writeChain.then((_) async {
      final payload = '$command\n';
      if (_isConnected && _port != null) {
        try {
          final data = Uint8List.fromList(utf8.encode(payload));
          final ok = await _port!.writeBytesFromUint8List(data, timeout: 1000);
          if (ok) {
            _addLog('TX', command);
          } else {
            _addLog('SYS', 'Write timed out or returned false for "$command"');
          }
          completer.complete(ok);
        } catch (e) {
          _addLog('SYS', 'Write failed ($command): $e');
          await disconnect();
          completer.complete(false);
        }
      } else {
        _addLog('TX', '[SIM] $command');
        completer.complete(true);
      }
    });
    return completer.future;
  }

  /// Ensures Arduino exits the blocking `while (isTalking == "True")` loop
  /// in `robot_latest.ino` before sending non-talking commands.
  Future<void> _ensureNotTalking() async {
    if (_isTalking) {
      _isTalking = false;
      await _writeRaw('stop Talking');
      notifyListeners();
    }
  }

  Future<void> sendRawCommand(String command) async {
    final trimmed = command.trim();
    if (trimmed.isEmpty) return;
    await _writeRaw(trimmed);
  }

  /// Waves left hand (`sayhi` in robot_latest.ino)
  Future<void> sayHi() async {
    await _ensureNotTalking();
    await _writeRaw('sayhi');
  }

  /// Sweeps neck servo 45 -> 135 -> 90 (`look` in robot_latest.ino)
  Future<void> lookAround() async {
    await _ensureNotTalking();
    await _writeRaw('look');
  }

  /// Starts talking hand gestures (`Talking` in robot_latest.ino)
  Future<void> startTalking() async {
    if (_isTalking || _surveillanceActive) return;
    _isTalking = true;
    await _writeRaw('Talking');
    notifyListeners();
  }

  /// Stops talking hand gestures (`stop Talking` in robot_latest.ino line 319)
  Future<void> stopTalking() async {
    if (!_isTalking) return;
    _isTalking = false;
    await _writeRaw('stop Talking');
    notifyListeners();
  }

  Future<void> moveForward() async {
    await _ensureNotTalking();
    await _writeRaw('move_forward');
  }

  Future<void> moveBackward() async {
    await _ensureNotTalking();
    await _writeRaw('move_backward');
  }

  Future<void> moveLeft() async {
    await _ensureNotTalking();
    await _writeRaw('move_left');
  }

  Future<void> moveRight() async {
    await _ensureNotTalking();
    await _writeRaw('move_right');
  }

  Future<void> stopMovement() async {
    await _ensureNotTalking();
    if (_surveillanceActive) {
      _surveillanceActive = false;
      await _writeRaw('surveillance_off');
    }
    await _writeRaw('stop');
    notifyListeners();
  }

  Future<void> setSurveillanceMode(bool enabled) async {
    await _ensureNotTalking();
    _surveillanceActive = enabled;
    await _writeRaw(enabled ? 'surveillance_on' : 'surveillance_off');
    notifyListeners();
  }

  Future<void> toggleSurveillanceMode() async {
    await setSurveillanceMode(!_surveillanceActive);
  }

  /// Toggles RC remote mode (`remote_on` / `remote_off` in robot_latest.ino).
  Future<void> setRemoteMode(bool enabled) async {
    await _ensureNotTalking();
    _remoteModeActive = enabled;
    await _writeRaw(enabled ? 'remote_on' : 'remote_off');
    notifyListeners();
  }

  Future<void> toggleRemoteMode() async {
    await setRemoteMode(!_remoteModeActive);
  }

  /// Directly controls neck, left hand, and/or right hand servos via JSON
  /// as parsed by `deserializeJson(doc, command)` in `robot_latest.ino`.
  /// Enforces strict mechanical safety limits:
  /// - Neck: 45°–135° (center 90°)
  /// - Left Hand: 0°–90° (down 0°, up 90°)
  /// - Right Hand: 70°–150° (down 70°, up 150°)
  Future<void> setServos({int? neck, int? leftHand, int? rightHand}) async {
    await _ensureNotTalking();
    final Map<String, int> payload = {};
    if (neck != null) {
      _neckAngle = neck.clamp(45, 135);
      payload['servo'] = _neckAngle;
    }
    if (leftHand != null) {
      _leftHandAngle = leftHand.clamp(0, 90);
      payload['left_hand'] = _leftHandAngle;
    }
    if (rightHand != null) {
      _rightHandAngle = rightHand.clamp(70, 150);
      payload['right_hand'] = _rightHandAngle;
    }
    if (payload.isEmpty) return;
    await _writeRaw(jsonEncode(payload));
    notifyListeners();
  }

  Future<void> resetServos() async {
    await setServos(neck: 90, leftHand: 0, rightHand: 70);
  }

  @override
  void dispose() {
    _readTimer?.cancel();
    if (_port != null) {
      try {
        _port!.close();
      } catch (_) {}
    }
    super.dispose();
  }
}
