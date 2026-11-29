import 'dart:async';
import 'dart:convert';
import 'dart:ui' show FontFeature;
import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:http/http.dart' as http;
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:permission_handler/permission_handler.dart';

const String apiBaseUrl = "http://63.187.131.29:8000";
const String gattServiceUuid = "19b10000-e8f2-537e-4f6c-d104768a1214";
const String gattBuzzerCharUuid = "19b10001-e8f2-537e-4f6c-d104768a1214";
const String gattBatteryServiceUuid = "0000180f-0000-1000-8000-00805f9b34fb";
const String gattBatteryCharUuid = "00002a19-0000-1000-8000-00805f9b34fb";
const String gattCustomBatteryCharUuid = "19b10002-e8f2-537e-4f6c-d104768a1214";

/// Domyślny, zahardkodowany próg wyzwalania alarmu (0x01) dla pracownika.
const double defaultRssiTriggerThreshold = -60.0;

const Color _bgCanvas = Color(0xFFF3F5F8);
const Color _inkPrimary = Color(0xFF0F172A);
const Color _inkMuted = Color(0xFF64748B);
const Color _borderSoft = Color(0xFFE2E8F0);
const Color _clientPickupColor = Color(0xFFD97706);
const Color _clientDropoffColor = Color(0xFF1E293B);
const Color _courierDropoffColor = Color(0xFF0F766E);
const Color _courierPickupColor = Color(0xFF475569);

/// Normalizuje adres MAC w dowolnym formacie (AABBCCDDEEFF, aa:bb:..., aa-bb-..., JSON)
/// do kanonicznego formatu AA:BB:CC:DD:EE:FF. Zwraca null, jeśli format jest błędny.
String? normalizeMacAddress(String raw) {
  var cleaned = raw.trim();
  if (cleaned.isEmpty) return null;

  if (cleaned.startsWith('{')) {
    try {
      final decoded = jsonDecode(cleaned);
      if (decoded is Map) {
        for (final key in ['mac_address', 'mac', 'address']) {
          final val = decoded[key]?.toString().trim();
          if (val != null && val.isNotEmpty) {
            cleaned = val;
            break;
          }
        }
      }
    } catch (_) {}
  }

  String? hexOnly;
  final sepMatch = RegExp(r'([0-9A-Fa-f]{2}(?:[:\-\s][0-9A-Fa-f]{2}){5})')
      .firstMatch(cleaned);
  if (sepMatch != null) {
    hexOnly = sepMatch.group(1)!.replaceAll(RegExp(r'[^0-9A-Fa-f]'), '').toUpperCase();
  } else {
    final plainMatch = RegExp(r'(?<![0-9A-Fa-f])([0-9A-Fa-f]{12})(?![0-9A-Fa-f])')
        .firstMatch(cleaned);
    if (plainMatch != null) {
      hexOnly = plainMatch.group(1)!.toUpperCase();
    }
  }

  if (hexOnly == null || hexOnly.length != 12) return null;
  return List.generate(6, (i) => hexOnly!.substring(i * 2, i * 2 + 2)).join(':');
}

void main() {
  runApp(const SmartLocatorApp());
}

class SmartLocatorApp extends StatelessWidget {
  const SmartLocatorApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'PUDO Lokalizator',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorSchemeSeed: _clientDropoffColor,
        scaffoldBackgroundColor: _bgCanvas,
        useMaterial3: true,
        appBarTheme: const AppBarTheme(
          backgroundColor: Colors.white,
          foregroundColor: _inkPrimary,
          elevation: 0,
          scrolledUnderElevation: 0,
        ),
      ),
      home: const HomeScreen(),
    );
  }
}

class QrScannerPage extends StatefulWidget {
  final String title;
  final bool allowManualInput;
  const QrScannerPage({
    super.key,
    required this.title,
    this.allowManualInput = true,
  });

  @override
  State<QrScannerPage> createState() => _QrScannerPageState();
}

class _QrScannerPageState extends State<QrScannerPage> {
  final MobileScannerController _scannerController = MobileScannerController();
  bool _scanned = false;
  bool _torchOn = false;

  @override
  void dispose() {
    _scannerController.dispose();
    super.dispose();
  }

  Future<void> _toggleTorch() async {
    try {
      await _scannerController.toggleTorch();
      if (mounted) setState(() => _torchOn = !_torchOn);
    } catch (_) {}
  }

  Future<void> _openManualDialog() async {
    _scanned = true;
    final ctrl = TextEditingController();
    final manual = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: const Text("Wpisz kod ręcznie"),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: InputDecoration(
            hintText: "Numer przesyłki lub kod QR",
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text("Anuluj")),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text("Zatwierdź"),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (manual != null && manual.isNotEmpty) {
      Navigator.of(context).pop(manual);
    } else {
      _scanned = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: _inkPrimary,
        foregroundColor: Colors.white,
        title: Text(widget.title, style: const TextStyle(fontSize: 17)),
        actions: [
          IconButton(
            icon: Icon(_torchOn ? Icons.flash_on : Icons.flash_off),
            tooltip: "Latarka",
            onPressed: _toggleTorch,
          ),
          if (widget.allowManualInput)
            IconButton(
              icon: const Icon(Icons.keyboard),
              tooltip: "Wpisz ręcznie",
              onPressed: _openManualDialog,
            ),
        ],
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(
            controller: _scannerController,
            onDetect: (BarcodeCapture capture) {
              if (_scanned) return;
              for (final barcode in capture.barcodes) {
                final value = barcode.rawValue;
                if (value != null && value.trim().isNotEmpty) {
                  _scanned = true;
                  Navigator.of(context).pop(value.trim());
                  break;
                }
              }
            },
          ),
          Center(
            child: Container(
              width: 250,
              height: 250,
              decoration: BoxDecoration(
                border: Border.all(color: _clientPickupColor, width: 3),
                borderRadius: BorderRadius.circular(22),
              ),
            ),
          ),
          Positioned(
            left: 24,
            right: 24,
            bottom: 42,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.65),
                borderRadius: BorderRadius.circular(14),
              ),
              child: const Text(
                "Nakieruj ramkę na kod QR z etykiety lub telefonu",
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white, fontSize: 14),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  List<dynamic> _packages = [];
  bool _loading = false;
  bool _showDelivered = false;

  @override
  void initState() {
    super.initState();
    _requestPermissions();
    _fetchPackages();
  }

  Future<void> _requestPermissions() async {
    await [
      Permission.bluetoothScan,
      Permission.bluetoothConnect,
      Permission.locationWhenInUse,
      Permission.camera,
    ].request();
  }

  Future<void> _fetchPackages() async {
    setState(() => _loading = true);
    try {
      final resp = await http.get(Uri.parse("$apiBaseUrl/api/packages"));
      if (resp.statusCode == 200) {
        setState(() => _packages = jsonDecode(resp.body));
      }
    } catch (e) {
      _showSnack("Błąd połączenia z serwerem: $e", isError: true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _showSnack(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        backgroundColor: isError ? const Color(0xFFB91C1C) : const Color(0xFF15803D),
        duration: const Duration(seconds: 4),
      ),
    );
  }

  Future<String?> _scanCode(String title, {bool allowManualInput = true}) async {
    return Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => QrScannerPage(title: title, allowManualInput: allowManualInput),
      ),
    );
  }

  Future<void> _showAcceptDialog({required bool isOutbound}) async {
    final codeCtrl = TextEditingController();
    final macCtrl = TextEditingController();
    final accent = isOutbound ? _clientDropoffColor : _courierDropoffColor;

    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                isOutbound ? Icons.archive_outlined : Icons.move_to_inbox,
                color: accent,
                size: 22,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                isOutbound ? "Przyjmij NADANIE od klienta" : "Przyjmij paczkę OD KURIERA",
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                "1. Etykieta przesyłki",
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: _inkMuted),
              ),
              const SizedBox(height: 6),
              TextField(
                controller: codeCtrl,
                decoration: InputDecoration(
                  labelText: "Kod paczki / ID InPost",
                  filled: true,
                  fillColor: _bgCanvas,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.qr_code_scanner),
                    tooltip: "Skanuj etykietę paczki",
                    onPressed: () async {
                      final scanned = await _scanCode(
                        "Skanuj etykietę InPost",
                        allowManualInput: false,
                      );
                      if (scanned != null) codeCtrl.text = scanned;
                    },
                  ),
                ),
              ),
              const SizedBox(height: 14),
              const Text(
                "2. Lokalizator przypinany do paczki",
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: _inkMuted),
              ),
              const SizedBox(height: 6),
              TextField(
                controller: macCtrl,
                textCapitalization: TextCapitalization.characters,
                decoration: InputDecoration(
                  labelText: "Adres MAC lokalizatora XIAO",
                  hintText: "AABBCCDDEEFF lub AA:BB:CC:DD:EE:FF",
                  filled: true,
                  fillColor: _bgCanvas,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.qr_code_scanner),
                    tooltip: "Skanuj QR lokalizatora",
                    onPressed: () async {
                      final scanned = await _scanCode(
                        "Skanuj QR lokalizatora (MAC)",
                        allowManualInput: false,
                      );
                      if (scanned != null) {
                        final normalized = normalizeMacAddress(scanned);
                        if (normalized != null) {
                          macCtrl.text = normalized;
                        } else {
                          macCtrl.text = scanned;
                          _showSnack(
                            "Zeskanowany QR nie zawiera poprawnego 12-znakowego MAC",
                            isError: true,
                          );
                        }
                      }
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text("Anuluj")),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: accent,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            onPressed: () async {
              final code = codeCtrl.text.trim();
              final normalizedMac = normalizeMacAddress(macCtrl.text);
              if (code.isEmpty) {
                _showSnack("Zeskanuj lub wpisz kod paczki", isError: true);
                return;
              }
              if (normalizedMac == null) {
                _showSnack(
                  "Nieprawidłowy MAC (wpisz 12 znaków hex, np. AABBCCDDEEFF)",
                  isError: true,
                );
                return;
              }
              Navigator.pop(ctx);
              await _submitAccept(code: code, mac: normalizedMac, isOutbound: isOutbound);
            },
            child: const Text("Sprawdź w InPost i połącz"),
          ),
        ],
      ),
    );
  }

  Future<void> _submitAccept({
    required String code,
    required String mac,
    required bool isOutbound,
  }) async {
    final endpoint = isOutbound
        ? "$apiBaseUrl/api/inpost/accept-outbound"
        : "$apiBaseUrl/api/inpost/accept-inbound";
    try {
      final resp = await http.post(
        Uri.parse(endpoint),
        headers: {"Content-Type": "application/json"},
        body: jsonEncode({"code": code, "mac_address": mac}),
      );
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body);
        await _fetchPackages();
        final label = isOutbound ? "Nadana w punkcie" : "Przyjęta do odbioru";
        _showSnack("$label: ${data['package_code']}");
      } else {
        final err = jsonDecode(resp.body)["detail"] ?? resp.body;
        _showSnack("Błąd: $err", isError: true);
      }
    } catch (e) {
      _showSnack("Błąd sieci: $e", isError: true);
    }
  }

  Future<void> _courierPickupFlow() async {
    final qr = await _scanCode("Skanuj QR kuriera (Nadanie)");
    if (qr == null) return;
    try {
      final resp = await http.post(
        Uri.parse("$apiBaseUrl/api/inpost/courier-pickup"),
        headers: {"Content-Type": "application/json"},
        body: jsonEncode({"code": qr}),
      );
      if (resp.statusCode == 200) {
        final pkg = jsonDecode(resp.body);
        await _fetchPackages();
        _openRadarSheet(pkg);
      } else {
        final err = jsonDecode(resp.body)["detail"] ?? resp.body;
        _showSnack("Błąd: $err", isError: true);
      }
    } catch (e) {
      _showSnack("Błąd sieci: $e", isError: true);
    }
  }

  Future<void> _clientPickupFlow() async {
    final qr = await _scanCode("Skanuj QR klienta (Odbiór)");
    if (qr == null) return;
    try {
      final resp = await http.post(
        Uri.parse("$apiBaseUrl/api/inpost/client-verify"),
        headers: {"Content-Type": "application/json"},
        body: jsonEncode({"code": qr}),
      );
      if (resp.statusCode == 200) {
        final pkg = jsonDecode(resp.body);
        await _fetchPackages();
        _openRadarSheet(pkg);
      } else {
        final err = jsonDecode(resp.body)["detail"] ?? resp.body;
        _showSnack("Odmowa: $err", isError: true);
      }
    } catch (e) {
      _showSnack("Błąd sieci: $e", isError: true);
    }
  }

  Future<void> _markAsDelivered(int packageId) async {
    try {
      final resp = await http.post(Uri.parse("$apiBaseUrl/api/packages/$packageId/deliver"));
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body);
        await _fetchPackages();
        _showSnack(data["inpost_sync_info"] ?? "Oznaczono jako wydaną!");
      } else {
        final err = jsonDecode(resp.body)["detail"] ?? resp.body;
        _showSnack("Błąd wydania: $err", isError: true);
      }
    } catch (e) {
      _showSnack("Błąd sieci: $e", isError: true);
    }
  }

  Future<void> _updateStatus(String mac, String status, {int? battery}) async {
    try {
      await http.patch(
        Uri.parse("$apiBaseUrl/api/packages/$mac/status"),
        headers: {"Content-Type": "application/json"},
        body: jsonEncode({"status": status, "battery_level": battery}),
      );
      await _fetchPackages();
    } catch (_) {}
  }

  Future<void> _updateBattery(String mac, int battery) async {
    try {
      await http.patch(
        Uri.parse("$apiBaseUrl/api/packages/$mac/battery"),
        headers: {"Content-Type": "application/json"},
        body: jsonEncode({"battery_level": battery}),
      );
      await _fetchPackages();
    } catch (_) {}
  }

  void _openRadarSheet(Map<String, dynamic> pkg) {
    final mac = pkg["mac_address"]?.toString();
    if (mac == null || mac.isEmpty) {
      _showSnack("Ta paczka nie ma przypiętego tagu BLE", isError: true);
      return;
    }
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => BleRadarSheet(
        pkg: pkg,
        onFound: (int? battery) async => _updateStatus(mac, "FOUND", battery: battery),
        onBatteryRead: (int battery) async => _updateBattery(mac, battery),
        onDeliver: () async => _markAsDelivered(pkg["id"]),
      ),
    ).then((_) => _fetchPackages());
  }

  Future<void> _locateAndOpen(Map<String, dynamic> pkg) async {
    final mac = pkg["mac_address"]?.toString();
    if (mac == null || mac.isEmpty) return;
    try {
      await http.post(Uri.parse("$apiBaseUrl/api/locate/$mac"));
    } catch (_) {}
    if (mounted) _openRadarSheet(pkg);
  }

  Widget _buildActionCard({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onPressed,
  }) {
    return Expanded(
      child: Material(
        color: color,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(14),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 10),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.all(7),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(icon, color: Colors.white, size: 20),
                ),
                const SizedBox(width: 9),
                Flexible(
                  child: Text(
                    label,
                    textAlign: TextAlign.left,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      height: 1.2,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFilterChip({
    required String label,
    required int count,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(vertical: 9),
          decoration: BoxDecoration(
            color: selected ? Colors.white : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            boxShadow: selected
                ? [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.06),
                blurRadius: 6,
                offset: const Offset(0, 2),
              ),
            ]
                : null,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? _inkPrimary : _inkMuted,
                ),
              ),
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                decoration: BoxDecoration(
                  color: selected ? _clientDropoffColor : _borderSoft,
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Text(
                  "$count",
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: selected ? Colors.white : _inkMuted,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  IconData _batteryIcon(int? level) {
    if (level == null) return Icons.battery_unknown;
    if (level >= 80) return Icons.battery_full;
    if (level >= 50) return Icons.battery_5_bar;
    if (level >= 25) return Icons.battery_3_bar;
    return Icons.battery_alert;
  }

  Color _batteryColor(int? level) {
    if (level == null) return _inkMuted;
    if (level >= 50) return const Color(0xFF15803D);
    if (level >= 20) return const Color(0xFFD97706);
    return const Color(0xFFDC2626);
  }

  @override
  Widget build(BuildContext context) {
    final activePackages = _packages.where((p) => p["status"] != "DELIVERED").toList();
    final deliveredPackages = _packages.where((p) => p["status"] == "DELIVERED").toList();
    final visiblePackages = _showDelivered ? deliveredPackages : activePackages;

    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                color: _clientPickupColor.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(Icons.inventory_2_rounded, color: _clientPickupColor, size: 20),
            ),
            const SizedBox(width: 10),
            const Text(
              "PUDO Lokalizator",
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            tooltip: "Odśwież listę",
            onPressed: _fetchPackages,
          ),
        ],
      ),
      body: Column(
        children: [
          Container(
            color: Colors.white,
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.only(left: 2, bottom: 6),
                  child: Text(
                    "KLIENT PRZY LADZIE",
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.8,
                      color: _inkMuted,
                    ),
                  ),
                ),
                Row(
                  children: [
                    _buildActionCard(
                      icon: Icons.qr_code_scanner,
                      label: "Wydaj klientowi\n(QR)",
                      color: _clientPickupColor,
                      onPressed: _clientPickupFlow,
                    ),
                    const SizedBox(width: 8),
                    _buildActionCard(
                      icon: Icons.archive_outlined,
                      label: "Nadanie\n(od klienta)",
                      color: _clientDropoffColor,
                      onPressed: () => _showAcceptDialog(isOutbound: true),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                const Padding(
                  padding: EdgeInsets.only(left: 2, bottom: 6),
                  child: Text(
                    "OBSŁUGA KURIERA",
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.8,
                      color: _inkMuted,
                    ),
                  ),
                ),
                Row(
                  children: [
                    _buildActionCard(
                      icon: Icons.move_to_inbox,
                      label: "Przyjmij\nod kuriera",
                      color: _courierDropoffColor,
                      onPressed: () => _showAcceptDialog(isOutbound: false),
                    ),
                    const SizedBox(width: 8),
                    _buildActionCard(
                      icon: Icons.local_shipping_outlined,
                      label: "Wydaj kurierowi\n(QR)",
                      color: _courierPickupColor,
                      onPressed: _courierPickupFlow,
                    ),
                  ],
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: _borderSoft),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
            child: Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: const Color(0xFFE5EAF0),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  _buildFilterChip(
                    label: "Na półce",
                    count: activePackages.length,
                    selected: !_showDelivered,
                    onTap: () => setState(() => _showDelivered = false),
                  ),
                  _buildFilterChip(
                    label: "Wydane",
                    count: deliveredPackages.length,
                    selected: _showDelivered,
                    onTap: () => setState(() => _showDelivered = true),
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : RefreshIndicator(
              onRefresh: _fetchPackages,
              child: visiblePackages.isEmpty
                  ? ListView(
                children: [
                  const SizedBox(height: 64),
                  Icon(
                    _showDelivered
                        ? Icons.check_circle_outline
                        : Icons.inventory_2_outlined,
                    size: 48,
                    color: Colors.grey.shade400,
                  ),
                  const SizedBox(height: 10),
                  Center(
                    child: Text(
                      _showDelivered
                          ? "Brak wydanych paczek"
                          : "Brak aktywnych paczek na półce",
                      style: const TextStyle(color: _inkMuted, fontSize: 15),
                    ),
                  ),
                ],
              )
                  : ListView.separated(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
                itemCount: visiblePackages.length,
                separatorBuilder: (_, __) => const SizedBox(height: 8),
                itemBuilder: (_, i) {
                  final p = visiblePackages[i];
                  final status = p["status"] ?? "IDLE";
                  final isDelivered = status == "DELIVERED";
                  final mac = p["mac_address"]?.toString();
                  final int? battery = p["battery_level"] is num
                      ? (p["battery_level"] as num).toInt()
                      : null;
                  final batColor = _batteryColor(battery);

                  return Material(
                    color: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: const BorderSide(color: _borderSoft),
                    ),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: (!isDelivered && mac != null && mac.isNotEmpty)
                          ? () => _locateAndOpen(p)
                          : null,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    "${p['package_code']}",
                                    style: TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 14,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                      color: isDelivered ? _inkMuted : _inkPrimary,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: batColor.withValues(alpha: 0.1),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          _batteryIcon(battery),
                                          size: 15,
                                          color: batColor,
                                        ),
                                        const SizedBox(width: 4),
                                        Text(
                                          battery != null ? "$battery%" : "—",
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w700,
                                            color: batColor,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 10),
                            if (isDelivered)
                              const Icon(Icons.check_circle, color: _inkMuted)
                            else
                              FilledButton.tonalIcon(
                                style: FilledButton.styleFrom(
                                  backgroundColor:
                                  _clientPickupColor.withValues(alpha: 0.14),
                                  foregroundColor: const Color(0xFFB45309),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 10,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                ),
                                icon: const Icon(Icons.radar, size: 18),
                                label: const Text(
                                  "Szukaj",
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13,
                                  ),
                                ),
                                onPressed: () => _locateAndOpen(p),
                              ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class BleRadarSheet extends StatefulWidget {
  final Map<String, dynamic> pkg;
  final Future<void> Function(int? battery) onFound;
  final Future<void> Function(int battery) onBatteryRead;
  final Future<void> Function() onDeliver;

  const BleRadarSheet({
    super.key,
    required this.pkg,
    required this.onFound,
    required this.onBatteryRead,
    required this.onDeliver,
  });

  @override
  State<BleRadarSheet> createState() => _BleRadarSheetState();
}

class _RssiSample {
  final DateTime timestamp;
  final int rssi;
  const _RssiSample(this.timestamp, this.rssi);
}

class _BleRadarSheetState extends State<BleRadarSheet> {
  final List<_RssiSample> _rssiBuffer = [];
  static const int _maxBufferSamples = 25;
  static const int _windowMs = 2000;
  static const int _minSamplesForTrigger = 5;
  static const Duration _uiRefreshInterval = Duration(milliseconds: 500);

  double _threshold = defaultRssiTriggerThreshold;
  double? _filteredRssi;
  int _averagedCount = 0;
  bool _alarmActive = false;
  bool _markedFound = false;
  bool _bleBusy = false;
  bool _disposed = false;
  bool _devMode = false;
  int? _batteryLevel;
  BluetoothDevice? _foundDevice;
  StreamSubscription<List<ScanResult>>? _scanSub;
  Timer? _uiTimer;
  Timer? _scanWatchdog;

  String get _targetMac {
    final raw = (widget.pkg["mac_address"] ?? "").toString();
    return normalizeMacAddress(raw) ?? raw.toUpperCase();
  }

  @override
  void initState() {
    super.initState();
    _batteryLevel = widget.pkg["battery_level"] is num
        ? (widget.pkg["battery_level"] as num).toInt()
        : null;
    _initBleRadar();
  }

  Future<void> _initBleRadar() async {
    _scanSub = FlutterBluePlus.onScanResults.listen((results) {
      final now = DateTime.now();
      for (final r in results) {
        if (r.device.remoteId.str.toUpperCase() == _targetMac) {
          _foundDevice = r.device;
          _collectRssiSample(r.rssi, now);
        }
      }
    });

    try {
      await FlutterBluePlus.stopScan();
    } catch (_) {}
    await _startBleScan();

    _uiTimer = Timer.periodic(_uiRefreshInterval, (_) => _processRssiTick());

    _scanWatchdog = Timer.periodic(const Duration(seconds: 3), (_) {
      if (!_disposed && !_bleBusy && !FlutterBluePlus.isScanningNow) {
        _startBleScan();
      }
    });
  }

  Future<void> _startBleScan() async {
    if (_disposed) return;
    try {
      await FlutterBluePlus.startScan(
        timeout: const Duration(minutes: 5),
        continuousUpdates: true,
        continuousDivisor: 1,
        androidScanMode: AndroidScanMode.lowLatency,
      );
    } catch (_) {}
  }

  void _collectRssiSample(int rssi, DateTime now) {
    if (rssi == 127 || rssi > 0 || rssi < -120) return;
    _rssiBuffer.add(_RssiSample(now, rssi));
    if (_rssiBuffer.length > _maxBufferSamples) {
      _rssiBuffer.removeAt(0);
    }
  }

  void _processRssiTick() {
    if (_disposed || !mounted) return;

    final now = DateTime.now();
    _rssiBuffer.removeWhere(
          (s) => now.difference(s.timestamp).inMilliseconds > _windowMs,
    );

    if (_rssiBuffer.isEmpty) {
      if (_averagedCount != 0) {
        setState(() => _averagedCount = 0);
      }
      return;
    }

    final sorted = _rssiBuffer.map((s) => s.rssi).toList()..sort();
    List<int> core;
    if (sorted.length >= 5) {
      final trim = (sorted.length * 0.2).floor().clamp(1, (sorted.length - 1) ~/ 2);
      core = sorted.sublist(trim, sorted.length - trim);
    } else if (sorted.length >= 3) {
      core = sorted.sublist(1, sorted.length - 1);
    } else {
      core = sorted;
    }

    final avg = core.reduce((a, b) => a + b) / core.length;
    final sampleCount = _rssiBuffer.length;

    setState(() {
      _filteredRssi = avg;
      _averagedCount = sampleCount;
    });

    if (!_alarmActive &&
        !_markedFound &&
        !_bleBusy &&
        _foundDevice != null &&
        sampleCount >= _minSamplesForTrigger &&
        avg >= _threshold) {
      _activateLocatorAlarm(_foundDevice!);
    }
  }

  Future<void> _activateLocatorAlarm(BluetoothDevice device) async {
    if (mounted) setState(() => _bleBusy = true);
    final battery = await _sendGattCommand(device, 0x01, readBattery: true);
    if (mounted) {
      setState(() {
        _alarmActive = true;
        _bleBusy = false;
        if (battery != null) _batteryLevel = battery;
      });
    }
    if (battery != null) {
      await widget.onBatteryRead(battery);
    }
  }

  Future<void> _stopAlarmAndMarkFound() async {
    if (_bleBusy) return;
    if (mounted) setState(() => _bleBusy = true);

    int? battery = _batteryLevel;
    if (_foundDevice != null) {
      final readBat = await _sendGattCommand(_foundDevice!, 0x00, readBattery: true);
      if (readBat != null) battery = readBat;
    }

    await widget.onFound(battery);
    if (mounted) {
      setState(() {
        _alarmActive = false;
        _markedFound = true;
        _bleBusy = false;
        if (battery != null) _batteryLevel = battery;
      });
    }
  }

  /// Wysyła komendę do lokalizatora (0x01 = ON, 0x00 = OFF), opcjonalnie czyta baterię
  /// i wznawia ciągłe skanowanie RSSI po rozłączeniu.
  Future<int?> _sendGattCommand(
      BluetoothDevice device,
      int commandByte, {
        bool readBattery = false,
      }) async {
    int? battery;
    try {
      await FlutterBluePlus.stopScan();
      await device.connect(license: License.free, timeout: const Duration(seconds: 5));
      final services = await device.discoverServices();
      for (final s in services) {
        final sUuid = s.uuid.toString().toLowerCase();
        if (sUuid == gattServiceUuid) {
          for (final c in s.characteristics) {
            final cUuid = c.uuid.toString().toLowerCase();
            if (cUuid == gattBuzzerCharUuid) {
              await c.write([commandByte]);
            } else if (readBattery && cUuid == gattCustomBatteryCharUuid) {
              final val = await c.read();
              if (val.isNotEmpty) battery = val.first.clamp(0, 100);
            }
          }
        } else if (readBattery && (sUuid == gattBatteryServiceUuid || sUuid == "180f")) {
          for (final c in s.characteristics) {
            final cUuid = c.uuid.toString().toLowerCase();
            if (cUuid == gattBatteryCharUuid || cUuid == "2a19") {
              final val = await c.read();
              if (val.isNotEmpty) battery = val.first.clamp(0, 100);
            }
          }
        }
      }
    } catch (_) {
    } finally {
      try {
        await device.disconnect();
      } catch (_) {}
      _rssiBuffer.clear();
      if (!_disposed && mounted) {
        await _startBleScan();
      }
    }
    return battery;
  }

  @override
  void dispose() {
    _disposed = true;
    _uiTimer?.cancel();
    _scanWatchdog?.cancel();
    _scanSub?.cancel();
    FlutterBluePlus.stopScan();
    super.dispose();
  }

  /// Zwraca poziom bliskości (0 = brak sygnału, 1 = czerwony, 2 = pomarańczowy,
  /// 3 = żółty, 4 = zielony) oraz kolor wypełnienia i ikony.
  ({int level, Color bg, Color fg, IconData icon}) _proximityVisual() {
    if (_markedFound) {
      return (
      level: 4,
      bg: const Color(0xFF16A34A),
      fg: Colors.white,
      icon: Icons.check_circle_rounded,
      );
    }
    if (_alarmActive) {
      return (
      level: 4,
      bg: const Color(0xFF16A34A),
      fg: Colors.white,
      icon: Icons.notifications_active_rounded,
      );
    }
    if (_filteredRssi == null) {
      return (
      level: 0,
      bg: const Color(0xFFE2E8F0),
      fg: _inkMuted,
      icon: Icons.radar_rounded,
      );
    }
    if (_filteredRssi! >= _threshold) {
      return (
      level: 4,
      bg: const Color(0xFF16A34A),
      fg: Colors.white,
      icon: Icons.notifications_active_rounded,
      );
    }
    if (_filteredRssi! >= _threshold - 10) {
      return (
      level: 3,
      bg: const Color(0xFFFACC15),
      fg: const Color(0xFF422006),
      icon: Icons.radar_rounded,
      );
    }
    if (_filteredRssi! >= _threshold - 20) {
      return (
      level: 2,
      bg: const Color(0xFFEA580C),
      fg: Colors.white,
      icon: Icons.radar_rounded,
      );
    }
    return (
    level: 1,
    bg: const Color(0xFFDC2626),
    fg: Colors.white,
    icon: Icons.radar_rounded,
    );
  }

  Widget _buildColorScaleBar(int activeLevel) {
    const colors = [
      Color(0xFFDC2626), // czerwony
      Color(0xFFEA580C), // pomarańczowy
      Color(0xFFFACC15), // żółty
      Color(0xFF16A34A), // zielony
    ];

    return Row(
      children: List.generate(colors.length, (index) {
        final isActive = activeLevel >= index + 1;
        return Expanded(
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            height: 10,
            margin: EdgeInsets.only(right: index < colors.length - 1 ? 6 : 0),
            decoration: BoxDecoration(
              color: isActive ? colors[index] : colors[index].withValues(alpha: 0.2),
              borderRadius: BorderRadius.circular(99),
            ),
          ),
        );
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isOutbound = widget.pkg["direction"] == "OUTBOUND";
    final visual = _proximityVisual();

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Stack(
              alignment: Alignment.center,
              children: [
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.grey.shade300,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(99),
                    onTap: () => setState(() => _devMode = !_devMode),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: _devMode ? _inkPrimary : _bgCanvas,
                        borderRadius: BorderRadius.circular(99),
                        border: Border.all(
                          color: _devMode ? _inkPrimary : _borderSoft,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.developer_mode,
                            size: 14,
                            color: _devMode ? Colors.white : _inkMuted,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            "DEV",
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.5,
                              color: _devMode ? Colors.white : _inkMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              "${widget.pkg['package_code']}",
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: _inkPrimary,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(height: 16),

            // Główny wskaźnik dla pracownika — wyłącznie kolor bliskości
            AnimatedContainer(
              duration: const Duration(milliseconds: 280),
              curve: Curves.easeInOut,
              width: double.infinity,
              height: 150,
              decoration: BoxDecoration(
                color: visual.bg,
                borderRadius: BorderRadius.circular(22),
              ),
              child: Center(
                child: Icon(
                  visual.icon,
                  size: 64,
                  color: visual.fg,
                ),
              ),
            ),
            const SizedBox(height: 12),
            _buildColorScaleBar(visual.level),

            // Panel widoczny wyłącznie po kliknięciu "DEV"
            if (_devMode) ...[
              const SizedBox(height: 16),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: _bgCanvas,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: _borderSoft),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          "TRYB DEWELOPERSKI",
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.7,
                            color: _inkMuted,
                          ),
                        ),
                        if (_threshold != defaultRssiTriggerThreshold)
                          GestureDetector(
                            onTap: () =>
                                setState(() => _threshold = defaultRssiTriggerThreshold),
                            child: Text(
                              "Reset (${defaultRssiTriggerThreshold.round()} dBm)",
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: _clientPickupColor,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      "RSSI: ${_filteredRssi == null ? 'brak' : '${_filteredRssi!.toStringAsFixed(1)} dBm'}  •  ramki: $_averagedCount",
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: _inkPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      "MAC: $_targetMac  •  Bateria: ${_batteryLevel != null ? '$_batteryLevel%' : '—'}",
                      style: const TextStyle(fontSize: 12, color: _inkMuted),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      "Alarm (0x01): ${_alarmActive ? 'AKTYWNY' : 'wyłączony'}  •  FOUND: ${_markedFound ? 'TAK' : 'NIE'}",
                      style: const TextStyle(fontSize: 12, color: _inkMuted),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        const Text(
                          "Próg:",
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                        ),
                        Expanded(
                          child: Slider(
                            min: -90,
                            max: -30,
                            divisions: 60,
                            value: _threshold,
                            label: "${_threshold.round()} dBm",
                            onChanged: (v) => setState(() => _threshold = v),
                          ),
                        ),
                        Text(
                          "${_threshold.round()} dBm",
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],

            const SizedBox(height: 18),
            if (!_markedFound)
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor:
                    _alarmActive ? const Color(0xFFEA580C) : _courierPickupColor,
                    padding: const EdgeInsets.symmetric(vertical: 15),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                  icon: _bleBusy
                      ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                  )
                      : const Icon(Icons.notifications_off_outlined),
                  label: Text(
                    _alarmActive
                        ? "Wyłącz lokalizator i oznacz jako ZNALEZIONO"
                        : "Oznacz jako ZNALEZIONO",
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  onPressed: _bleBusy ? null : _stopAlarmAndMarkFound,
                ),
              ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF15803D),
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                icon: const Icon(Icons.check_circle_outline),
                label: Text(
                  isOutbound ? "Potwierdź wydanie KURIEROWI" : "Potwierdź wydanie KLIENTOWI",
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
                onPressed: () async {
                  if (_alarmActive && _foundDevice != null) {
                    await _sendGattCommand(_foundDevice!, 0x00);
                  }
                  await widget.onDeliver();
                  if (context.mounted) Navigator.pop(context);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}