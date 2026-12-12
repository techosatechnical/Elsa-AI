import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../services/keyboard_service.dart';

/// Kiosk Wi-Fi & Ethernet status indicator + interactive network selector panel
/// (adapted from Sentosa kiosk setup using `netsh` + `Wlanapi.dll`).
class WifiStatusWidget extends StatefulWidget {
  const WifiStatusWidget({super.key});

  @override
  State<WifiStatusWidget> createState() => _WifiStatusWidgetState();
}

class _WifiStatusWidgetState extends State<WifiStatusWidget> {
  bool _isConnected = false;
  bool _isConnecting = false;
  bool _isEthernet = false;
  String _ssid = 'Disconnected';
  int _signalStrength = 0;
  Timer? _timer;

  bool _isCheckingStatus = false;
  DateTime? _connectingStartTime;

  @override
  void initState() {
    super.initState();
    _checkWifiStatus();
    _timer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => _checkWifiStatus(),
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _checkWifiStatus() async {
    if (_isCheckingStatus || !Platform.isWindows) return;
    _isCheckingStatus = true;
    try {
      bool ethernetConnected = false;
      String? ethernetName;
      try {
        final ifResult = await Process.run(
          'netsh',
          ['interface', 'show', 'interface'],
        );
        if (ifResult.exitCode == 0) {
          final lines = ifResult.stdout.toString().split('\n');
          for (final line in lines) {
            final parts = line.trim().split(RegExp(r'\s{2,}'));
            if (parts.length >= 4) {
              final state = parts[1].trim().toLowerCase();
              final name = parts[3].trim();
              final nameLower = name.toLowerCase();
              if (state == 'connected' &&
                  (nameLower.contains('ethernet') ||
                      nameLower.contains('lan') ||
                      nameLower.contains('local area connection')) &&
                  !nameLower.startsWith('v') &&
                  !nameLower.contains('virtual') &&
                  !nameLower.contains('pseudo') &&
                  !nameLower.contains('loopback')) {
                ethernetConnected = true;
                ethernetName = name;
                break;
              }
            }
          }
        }
      } catch (_) {}

      if (ethernetConnected) {
        if (mounted) {
          setState(() {
            _isConnected = true;
            _isConnecting = false;
            _isEthernet = true;
            _connectingStartTime = null;
            _ssid = ethernetName ?? 'Ethernet';
            _signalStrength = 100;
          });
        }
        return;
      }

      final result = await Process.run('netsh', ['wlan', 'show', 'interfaces']);
      final output = result.stdout.toString();
      final stateMatch = RegExp(r'State\s*:\s*([a-zA-Z]+)').firstMatch(output);
      final stateStr = stateMatch?.group(1)?.toLowerCase() ?? '';

      if (stateStr == 'connected') {
        final ssidMatch = RegExp(r'SSID\s*:\s*(.+)').firstMatch(output);
        final signalMatch = RegExp(r'Signal\s*:\s*(\d+)%').firstMatch(output);

        if (mounted) {
          setState(() {
            _isConnected = true;
            _isConnecting = false;
            _isEthernet = false;
            _connectingStartTime = null;
            _ssid = ssidMatch?.group(1)?.trim() ?? 'Connected';
            _signalStrength = int.tryParse(signalMatch?.group(1) ?? '0') ?? 0;
          });
        }
      } else if (stateStr == 'connecting' ||
          stateStr == 'associating' ||
          stateStr == 'authenticating') {
        if (mounted) {
          setState(() {
            _isConnected = false;
            _isConnecting = true;
            _isEthernet = false;
            _ssid = 'Connecting...';
            _signalStrength = 0;
          });
        }
      } else {
        if (_connectingStartTime != null &&
            DateTime.now().difference(_connectingStartTime!).inSeconds < 10) {
          return;
        }
        if (mounted) {
          setState(() {
            _isConnected = false;
            _isConnecting = false;
            _isEthernet = false;
            _ssid = 'Disconnected';
            _signalStrength = 0;
          });
        }
      }
    } catch (_) {
    } finally {
      _isCheckingStatus = false;
    }
  }

  IconData _getWifiIcon() {
    if (_isEthernet && _isConnected) return Icons.lan_rounded;
    if (!_isConnected) return Icons.wifi_off_rounded;
    if (_signalStrength > 75) return Icons.wifi_rounded;
    if (_signalStrength > 50) return Icons.network_wifi_3_bar_rounded;
    if (_signalStrength > 25) return Icons.network_wifi_2_bar_rounded;
    return Icons.network_wifi_1_bar_rounded;
  }

  void _forceConnectingState() {
    if (!mounted) return;
    setState(() {
      _connectingStartTime = DateTime.now();
      _isConnected = false;
      _isConnecting = true;
      _ssid = 'Connecting...';
      _signalStrength = 0;
    });
  }

  void _showNetworkPanel() {
    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss',
      barrierColor: Colors.black.withValues(alpha: 0.45),
      transitionDuration: const Duration(milliseconds: 200),
      pageBuilder: (context, animation, secondaryAnimation) {
        return Align(
          alignment: Alignment.topRight,
          child: Padding(
            padding: const EdgeInsets.only(top: 72, right: 24),
            child: Material(
              color: Colors.transparent,
              child: WifiNetworkPanel(onConnecting: _forceConnectingState),
            ),
          ),
        );
      },
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        return FadeTransition(
          opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0.0, -0.05),
              end: Offset.zero,
            ).animate(
              CurvedAnimation(parent: animation, curve: Curves.easeOut),
            ),
            child: child,
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: _showNetworkPanel,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.45),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.25),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                _getWifiIcon(),
                size: 16,
                color: _isConnected
                    ? const Color(0xFF38BDF8)
                    : (_isConnecting
                        ? const Color(0xFFF59E0B)
                        : Colors.white54),
              ),
              const SizedBox(width: 6),
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: _isConnected
                      ? const Color(0xFF22C55E)
                      : (_isConnecting
                          ? const Color(0xFFF59E0B)
                          : Colors.white38),
                ),
              ),
              const SizedBox(width: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 110),
                child: Text(
                  _ssid,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: Colors.white,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class WifiNetworkPanel extends StatefulWidget {
  final VoidCallback onConnecting;
  const WifiNetworkPanel({super.key, required this.onConnecting});

  @override
  State<WifiNetworkPanel> createState() => _WifiNetworkPanelState();
}

class _WifiNetworkPanelState extends State<WifiNetworkPanel> {
  bool _isLoading = true;
  bool _isBackgroundScanning = false;
  List<Map<String, String>> _networks = [];
  String? _selectedSsidForPassword;
  String? _passwordError;
  String _selectedAuth = '';
  String _selectedEnc = '';
  String _tempPassword = '';
  bool _showPassword = false;

  void _openOnScreenKeyboard() {
    KeyboardService.openOnScreenKeyboard();
  }

  String _escapeXml(String input) {
    return input
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('"', '&quot;')
        .replaceAll("'", '&apos;');
  }

  String _mapAuthToXml(String authStr) {
    final auth = authStr.toLowerCase();
    if (auth.contains('wpa3')) return 'WPA3SAE';
    if (auth.contains('wpa2') && auth.contains('personal')) return 'WPA2PSK';
    if (auth.contains('wpa') && auth.contains('personal')) return 'WPAPSK';
    if (auth.contains('wpa2') && auth.contains('enterprise')) return 'WPA2';
    return 'WPA2PSK';
  }

  String _mapEncToXml(String encStr) {
    final enc = encStr.toLowerCase();
    if (enc.contains('ccmp')) return 'AES';
    if (enc.contains('tkip')) return 'TKIP';
    if (enc.contains('none')) return 'none';
    return 'AES';
  }

  @override
  void initState() {
    super.initState();
    _loadNetworksFast();
  }

  Future<void> _loadNetworksFast() async {
    setState(() => _isLoading = true);
    await _fetchAndParseNetworks();
    if (mounted) setState(() => _isLoading = false);
    _runHardwareScan();
  }

  Future<void> _runHardwareScan() async {
    if (_isBackgroundScanning) return;
    if (mounted) setState(() => _isBackgroundScanning = true);

    try {
      const psCommand = r'''
$source = @"
using System;
using System.Runtime.InteropServices;
public class WiFiScan {
    [DllImport("Wlanapi.dll")]
    public static extern uint WlanOpenHandle(uint dwClientVersion, IntPtr pReserved, out uint pdwNegotiatedVersion, out IntPtr ClientHandle);
    [DllImport("Wlanapi.dll")]
    public static extern uint WlanEnumInterfaces(IntPtr ClientHandle, IntPtr pReserved, out IntPtr ppInterfaceList);
    [DllImport("Wlanapi.dll")]
    public static extern uint WlanScan(IntPtr ClientHandle, ref Guid pInterfaceGuid, IntPtr pDot11Ssid, IntPtr pIeData, IntPtr pReserved);
    [DllImport("Wlanapi.dll")]
    public static extern void WlanFreeMemory(IntPtr pMemory);
    [DllImport("Wlanapi.dll")]
    public static extern uint WlanCloseHandle(IntPtr ClientHandle, IntPtr pReserved);
    public static void Scan() {
        uint negotiatedVersion;
        IntPtr clientHandle;
        if (WlanOpenHandle(2, IntPtr.Zero, out negotiatedVersion, out clientHandle) == 0) {
            IntPtr pInterfaceList;
            if (WlanEnumInterfaces(clientHandle, IntPtr.Zero, out pInterfaceList) == 0) {
                int numItems = Marshal.ReadInt32(pInterfaceList, 0);
                if (numItems > 0) {
                    IntPtr pGuid = new IntPtr(pInterfaceList.ToInt64() + 8);
                    Guid guid = (Guid)Marshal.PtrToStructure(pGuid, typeof(Guid));
                    WlanScan(clientHandle, ref guid, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero);
                }
                WlanFreeMemory(pInterfaceList);
            }
            WlanCloseHandle(clientHandle, IntPtr.Zero);
        }
    }
}
"@;
Add-Type -TypeDefinition $source;
[WiFiScan]::Scan();
''';
      await Process.run('powershell', ['-NoProfile', '-Command', psCommand]);
      await Future.delayed(const Duration(seconds: 2));
      await _fetchAndParseNetworks();
    } catch (_) {}

    if (mounted) setState(() => _isBackgroundScanning = false);
  }

  Future<void> _fetchAndParseNetworks() async {
    try {
      final result = await Process.run('netsh', ['wlan', 'show', 'networks']);
      final output = result.stdout.toString();

      final networks = <Map<String, String>>[];
      final lines = output.split('\n');
      String currentSsid = '';

      for (final line in lines) {
        if (line.trim().startsWith('SSID')) {
          final parts = line.split(':');
          if (parts.length > 1) {
            currentSsid = parts.sublist(1).join(':').trim();
            if (currentSsid.isNotEmpty) {
              networks.add({'ssid': currentSsid, 'auth': '', 'enc': ''});
            }
          }
        } else if (line.trim().startsWith('Authentication') &&
            currentSsid.isNotEmpty) {
          final parts = line.split(':');
          if (parts.length > 1 && networks.isNotEmpty) {
            networks.last['auth'] = parts.sublist(1).join(':').trim();
          }
        } else if (line.trim().startsWith('Encryption') &&
            currentSsid.isNotEmpty) {
          final parts = line.split(':');
          if (parts.length > 1 && networks.isNotEmpty) {
            networks.last['enc'] = parts.sublist(1).join(':').trim();
          }
        }
      }

      if (mounted) {
        setState(() {
          _networks = networks;
          _isLoading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<bool> _verifyConnection(String targetSsid) async {
    for (int i = 0; i < 30; i++) {
      await Future.delayed(const Duration(seconds: 1));
      final statusResult = await Process.run(
        'netsh',
        ['wlan', 'show', 'interfaces'],
      );
      final statusOut = statusResult.stdout.toString().toLowerCase();

      final stateMatch = RegExp(r'state\s*:\s*(.+)').firstMatch(statusOut);
      final stateStr = stateMatch?.group(1)?.trim() ?? '';

      if (stateStr == 'connected') {
        final ssidMatch = RegExp(r'\bssid\s*:\s*(.+)').firstMatch(statusOut);
        final connectedSsid = ssidMatch?.group(1)?.trim() ?? '';
        if (connectedSsid == targetSsid.toLowerCase()) {
          return true;
        }
      } else if (stateStr == 'disconnected' && i >= 4) {
        return false;
      }
    }
    return false;
  }

  Future<void> _connectToNetwork(String ssid, String auth, String enc) async {
    if (_isLoading) return;
    final isSecure = auth != 'Open' && auth.isNotEmpty;

    bool isSaved = false;
    try {
      final profileResult = await Process.run(
        'netsh',
        ['wlan', 'show', 'profiles', 'name="$ssid"'],
      );
      isSaved = profileResult.exitCode == 0;
    } catch (_) {}

    if (!isSecure || isSaved) {
      widget.onConnecting();
      setState(() => _isLoading = true);
      await Process.run('netsh', ['wlan', 'connect', 'name="$ssid"']);
      final connected = await _verifyConnection(ssid);
      if (mounted) {
        setState(() => _isLoading = false);
        if (connected) {
          Navigator.of(context).pop();
        } else if (isSaved && isSecure) {
          await Process.run(
            'netsh',
            ['wlan', 'delete', 'profile', 'name="$ssid"'],
          );
          setState(() {
            _selectedSsidForPassword = ssid;
            _selectedAuth = auth;
            _selectedEnc = enc;
            _tempPassword = '';
            _passwordError = 'Connection failed. Password may have changed.';
          });
        }
      }
      return;
    }

    setState(() {
      if (_selectedSsidForPassword == ssid) {
        _selectedSsidForPassword = null;
        _passwordError = null;
      } else {
        _selectedSsidForPassword = ssid;
        _selectedAuth = auth;
        _selectedEnc = enc;
        _tempPassword = '';
        _passwordError = null;
        _openOnScreenKeyboard();
      }
    });
  }

  Future<void> _submitPassword(String ssid) async {
    if (_isLoading || _tempPassword.length < 8) return;

    widget.onConnecting();
    setState(() => _isLoading = true);

    final escapedSsid = _escapeXml(ssid);
    final escapedPassword = _escapeXml(_tempPassword);
    final xmlAuth = _mapAuthToXml(_selectedAuth);
    final xmlEnc = _mapEncToXml(_selectedEnc);

    final tempDir = Directory.systemTemp;
    final safeSsidForFile = ssid.replaceAll(RegExp(r'[<>:"/\\|?*]'), '_');
    final file = File('${tempDir.path}\\wifi_profile_$safeSsidForFile.xml');

    try {
      final xml = '''<?xml version="1.0"?>
<WLANProfile xmlns="http://www.microsoft.com/networking/WLAN/profile/v1">
    <name>$escapedSsid</name>
    <SSIDConfig>
        <SSID>
            <name>$escapedSsid</name>
        </SSID>
    </SSIDConfig>
    <connectionType>ESS</connectionType>
    <connectionMode>auto</connectionMode>
    <MSM>
        <security>
            <authEncryption>
                <authentication>$xmlAuth</authentication>
                <encryption>$xmlEnc</encryption>
                <useOneX>false</useOneX>
            </authEncryption>
            <sharedKey>
                <keyType>passPhrase</keyType>
                <protected>false</protected>
                <keyMaterial>$escapedPassword</keyMaterial>
            </sharedKey>
        </security>
    </MSM>
</WLANProfile>''';
      await file.writeAsString(xml);

      await Process.run(
        'netsh',
        ['wlan', 'add', 'profile', 'filename="${file.path}"'],
      );
      await Process.run('netsh', ['wlan', 'connect', 'name="$ssid"']);

      final connected = await _verifyConnection(ssid);
      if (!connected) {
        await Process.run(
          'netsh',
          ['wlan', 'delete', 'profile', 'name="$ssid"'],
        );
        if (mounted) {
          setState(() {
            _passwordError = 'Incorrect password or cannot connect';
            _isLoading = false;
          });
        }
        return;
      }

      if (mounted) {
        setState(() {
          _isLoading = false;
          _selectedSsidForPassword = null;
          _passwordError = null;
        });
        Navigator.of(context).pop();
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _passwordError = 'System error occurred';
          _isLoading = false;
        });
      }
    } finally {
      if (await file.exists()) {
        await file.delete();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 330,
      constraints: const BoxConstraints(maxHeight: 420),
      decoration: BoxDecoration(
        color: const Color(0xF20F172A),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white.withValues(alpha: 0.2)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.45),
            blurRadius: 24,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.all(18),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Row(
                  children: [
                    Icon(Icons.wifi_rounded, color: Color(0xFF38BDF8), size: 20),
                    SizedBox(width: 10),
                    Text(
                      'Wi-Fi Networks',
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
                if (_isLoading || _isBackgroundScanning)
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Color(0xFF38BDF8),
                    ),
                  )
                else
                  InkWell(
                    onTap: _runHardwareScan,
                    borderRadius: BorderRadius.circular(20),
                    child: const Icon(
                      Icons.refresh_rounded,
                      size: 20,
                      color: Colors.white70,
                    ),
                  ),
              ],
            ),
          ),
          const Divider(height: 1, color: Colors.white12),
          if (!_isLoading && _networks.isEmpty)
            const Padding(
              padding: EdgeInsets.all(28),
              child: Text(
                'No networks found.',
                style: TextStyle(color: Colors.white54),
              ),
            )
          else
            Flexible(
              child: ListView.builder(
                padding: const EdgeInsets.symmetric(vertical: 6),
                shrinkWrap: true,
                itemCount: _networks.length,
                itemBuilder: (context, index) {
                  final network = _networks[index];
                  final ssid = network['ssid'] ?? 'Unknown';
                  final auth = network['auth'] ?? '';
                  final enc = network['enc'] ?? '';
                  final isSecure = auth != 'Open';
                  final isExpanded = _selectedSsidForPassword == ssid;

                  return Column(
                    children: [
                      InkWell(
                        onTap: _isLoading
                            ? null
                            : () => _connectToNetwork(ssid, auth, enc),
                        child: Container(
                          color: isExpanded
                              ? Colors.white.withValues(alpha: 0.08)
                              : Colors.transparent,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 11,
                          ),
                          child: Row(
                            children: [
                              Icon(
                                isSecure
                                    ? Icons.wifi_lock_rounded
                                    : Icons.wifi_rounded,
                                color: Colors.white,
                                size: 19,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      ssid,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w600,
                                        color: Colors.white,
                                      ),
                                    ),
                                    if (isSecure)
                                      const Text(
                                        'Secured',
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          color: Colors.white54,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (isExpanded)
                        Container(
                          color: Colors.white.withValues(alpha: 0.06),
                          padding: const EdgeInsets.fromLTRB(18, 4, 18, 14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              TextField(
                                obscureText: !_showPassword,
                                autofocus: true,
                                onTap: _openOnScreenKeyboard,
                                style: const TextStyle(
                                  fontSize: 13,
                                  color: Colors.white,
                                ),
                                decoration: InputDecoration(
                                  hintText: 'Enter network password',
                                  hintStyle:
                                      const TextStyle(color: Colors.white38),
                                  filled: true,
                                  fillColor: Colors.black.withValues(alpha: 0.4),
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 10,
                                  ),
                                  suffixIcon: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      IconButton(
                                        icon: Icon(
                                          _showPassword
                                              ? Icons.visibility_off_rounded
                                              : Icons.visibility_rounded,
                                          size: 18,
                                          color: Colors.white60,
                                        ),
                                        onPressed: () => setState(
                                          () => _showPassword = !_showPassword,
                                        ),
                                      ),
                                      IconButton(
                                        icon: const Icon(
                                          Icons.keyboard_rounded,
                                          size: 19,
                                          color: Color(0xFF38BDF8),
                                        ),
                                        onPressed: _openOnScreenKeyboard,
                                        tooltip: 'Open On-Screen Keyboard',
                                      ),
                                    ],
                                  ),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(8),
                                    borderSide:
                                        const BorderSide(color: Colors.white24),
                                  ),
                                ),
                                onChanged: (val) => setState(() {
                                  _tempPassword = val;
                                  _passwordError = null;
                                }),
                                onSubmitted: (_) => _submitPassword(ssid),
                              ),
                              if (_passwordError != null)
                                Padding(
                                  padding: const EdgeInsets.only(top: 6),
                                  child: Text(
                                    _passwordError!,
                                    style: const TextStyle(
                                      color: Color(0xFFFCA5A5),
                                      fontSize: 12,
                                    ),
                                  ),
                                ),
                              const SizedBox(height: 10),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.end,
                                children: [
                                  TextButton(
                                    onPressed: _isLoading
                                        ? null
                                        : () => setState(
                                              () => _selectedSsidForPassword =
                                                  null,
                                            ),
                                    child: const Text('Cancel'),
                                  ),
                                  const SizedBox(width: 8),
                                  FilledButton(
                                    onPressed: (_tempPassword.length >= 8 &&
                                            !_isLoading)
                                        ? () => _submitPassword(ssid)
                                        : null,
                                    style: FilledButton.styleFrom(
                                      backgroundColor: const Color(0xFF0284C7),
                                    ),
                                    child: const Text('Connect'),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}
