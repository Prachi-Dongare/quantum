import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_accessibility_service/flutter_accessibility_service.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart'
    hide NotificationVisibility;
import 'package:flutter_local_notifications/flutter_local_notifications.dart'
    as fln;
import 'package:http/http.dart' as http;
import 'dart:convert';
import 'dart:async';

final fln.FlutterLocalNotificationsPlugin _notificationsPlugin =
    fln.FlutterLocalNotificationsPlugin();

const MethodChannel _overlayChannel = MethodChannel('com.scamshield/overlay');

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await _initNotifications();
  _initForegroundTask();
  runApp(const MyApp());
}

Future<void> _initNotifications() async {
  const android = fln.AndroidInitializationSettings('@mipmap/ic_launcher');
  const settings = fln.InitializationSettings(android: android);
  await _notificationsPlugin.initialize(settings);

  const highChannel = fln.AndroidNotificationChannel(
    'scamshield_high',
    'ScamShield HIGH Risk',
    description: 'Alerts for high-risk scam messages',
    importance: fln.Importance.max,
    playSound: true,
    enableVibration: true,
  );
  const mediumChannel = fln.AndroidNotificationChannel(
    'scamshield_medium',
    'ScamShield MEDIUM Risk',
    description: 'Alerts for medium-risk messages',
    importance: fln.Importance.high,
    playSound: true,
  );

  final androidPlugin = _notificationsPlugin
      .resolvePlatformSpecificImplementation<
          fln.AndroidFlutterLocalNotificationsPlugin>();
  await androidPlugin?.createNotificationChannel(highChannel);
  await androidPlugin?.createNotificationChannel(mediumChannel);
}

void _initForegroundTask() {
  FlutterForegroundTask.init(
    androidNotificationOptions: AndroidNotificationOptions(
      channelId: 'scamshield_service',
      channelName: 'ScamShield Protection',
      channelDescription: 'ScamShield is actively monitoring for scams',
      channelImportance: NotificationChannelImportance.LOW,
      priority: NotificationPriority.LOW,
    ),
    iosNotificationOptions: const IOSNotificationOptions(),
    foregroundTaskOptions: ForegroundTaskOptions(
      eventAction: ForegroundTaskEventAction.repeat(5000),
      autoRunOnBoot: true,
      allowWakeLock: true,
      allowWifiLock: true,
    ),
  );
}

Future<void> _showNotification({
  required String risk,
  required String appLabel,
  required String category,
  required String reason,
  required double confidence,
}) async {
  final isHigh = risk == 'HIGH';
  final color = isHigh ? const Color(0xFFB71C1C) : const Color(0xFFE65100);
  final channelId = isHigh ? 'scamshield_high' : 'scamshield_medium';
  final emoji = isHigh ? '🔴' : '🟡';

  final androidDetails = fln.AndroidNotificationDetails(
    channelId,
    isHigh ? 'ScamShield HIGH Risk' : 'ScamShield MEDIUM Risk',
    channelDescription: 'ScamShield scam alert',
    importance: fln.Importance.max,
    priority: fln.Priority.high,
    ticker: '$emoji $risk RISK detected in $appLabel',
    styleInformation: fln.BigTextStyleInformation(
      reason,
      contentTitle:
          '$emoji $risk RISK in $appLabel — ${confidence.toStringAsFixed(1)}%',
      summaryText: category,
    ),
    color: color,
    colorized: true,
    category: fln.AndroidNotificationCategory.alarm,
    fullScreenIntent: isHigh,
    visibility: fln.NotificationVisibility.public,
  );

  await _notificationsPlugin.show(
    DateTime.now().millisecondsSinceEpoch ~/ 1000,
    '$emoji $risk RISK detected in $appLabel',
    reason,
    fln.NotificationDetails(android: androidDetails),
  );
}

Future<void> _showOverlay({
  required String risk,
  required String appLabel,
  required String category,
  required String reason,
  required double confidence,
}) async {
  try {
    await _overlayChannel.invokeMethod('showOverlay', {
      'risk': risk,
      'app': appLabel,
      'category': category,
      'reason': reason,
      'confidence': confidence,
    });
  } catch (_) {}
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'ScamShield',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.red),
        useMaterial3: true,
      ),
      home: const HomeScreen(),
    );
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  bool _isProtectionOn = false;
  final List<Map<String, dynamic>> _logs = [];

  // ── Change to your Flask backend IP ───────────────────────────────────────
  final String apiUrl = 'http://10.224.22.59:5000/analyze';

  final Set<String> _checkedTexts = {};
  final Map<String, DateTime> _lastCallPerApp = {};

  // Minimum text length to bother analyzing
  static const int _minTextLength = 15;

  // UI strings to ignore from accessibility nodes
  static const List<String> _uiJunk = [
    'reply', 'forward', 'more options', 'search', 'new chat',
    'archive', 'mark as read', 'delete', 'mute', 'back',
    'today', 'yesterday', 'delivered', 'seen', 'read',
    'typing...', 'online', 'last seen', 'voice message',
    'photo', 'video', 'sticker', 'gif', 'document',
    'contact', 'location', 'unread messages', 'unread',
    'mspancount', 'mtext', 'null',
  ];

  final List<String> targetApps = [
    'com.whatsapp', 'com.whatsapp.w4b',
    'com.instagram.android',
    'org.telegram.messenger', 'org.telegram.messenger.web',
    'com.android.mms', 'com.google.android.apps.messaging',
    'com.samsung.android.messaging', 'com.android.messaging',
    'com.concentrix.sms',
    'com.google.android.gm',
    'com.microsoft.office.outlook',
    'com.yahoo.mobile.client.android.mail',
    'com.zoho.mail',
    'org.thoughtcrime.securesms',
  ];

  @override
  void initState() {
    super.initState();
    _checkPermissionAndListen();
    _requestOverlayPermission();
  }

  Future<void> _requestOverlayPermission() async {
    try {
      await _overlayChannel.invokeMethod('requestOverlayPermission');
    } catch (_) {}
  }

  Future<void> _checkPermissionAndListen() async {
    final enabled =
        await FlutterAccessibilityService.isAccessibilityPermissionEnabled();
    setState(() => _isProtectionOn = enabled);
    if (enabled) {
      await _startForegroundTask();
      _startListening();
    }
  }

  Future<void> _startForegroundTask() async {
    if (await FlutterForegroundTask.isRunningService) return;
    await FlutterForegroundTask.startService(
      notificationTitle: '🛡️ ScamShield Active',
      notificationText: 'Monitoring WhatsApp, SMS, Instagram & more',
      callback: null,
    );
  }

  Future<void> _requestPermissions() async {
    await FlutterAccessibilityService.requestAccessibilityPermission();
    await Future.delayed(const Duration(seconds: 2));
    final enabled =
        await FlutterAccessibilityService.isAccessibilityPermissionEnabled();
    setState(() => _isProtectionOn = enabled);
    if (enabled) {
      await _startForegroundTask();
      _startListening();
    }
  }

  void _addLog(Map<String, dynamic> entry) {
    setState(() {
      _logs.insert(0, entry);
      if (_logs.length > 60) _logs.removeLast();
    });
  }

  // Filter out UI chrome, timestamps, pure symbols
  bool _isJunk(String text) {
    final lower = text.toLowerCase().trim();
    if (lower.length < _minTextLength) return true;
    for (final junk in _uiJunk) {
      if (lower == junk) return true;
    }
    // Pure numbers/symbols only
    if (RegExp(r'^[\d\s\W]+$').hasMatch(lower)) return true;
    // Timestamps like "1:14 am"
    if (RegExp(r'^\d{1,2}:\d{2}\s*(am|pm)?$', caseSensitive: false)
        .hasMatch(lower)) return true;
    return false;
  }

  void _startListening() {
    _addLog({
      'risk': 'SYSTEM',
      'app': 'ScamShield',
      'text': 'Protection is now active!',
      'confidence': null,
      'category': null,
      'reason': null,
      'patterns': <String>[],
      'keywords': <String>[],
      'highlighted': null,
      'low_confidence': false,
    });

    FlutterAccessibilityService.accessStream.listen((event) {
      final packageName = event.packageName ?? '';
      final isTargetApp = targetApps.any((app) => packageName.contains(app));
      if (!isTargetApp) return;

      // Per-app rate limit: 1 call per 3 seconds
      final now = DateTime.now();
      final lastCall = _lastCallPerApp[packageName];
      if (lastCall != null && now.difference(lastCall).inSeconds < 3) return;

      // Collect all text candidates from event + subnodes
      final candidates = <String>[];
      if (event.text != null && event.text!.isNotEmpty) {
        candidates.add(event.text!.trim());
      }
      if (event.subNodes != null) {
        for (final node in event.subNodes!) {
          if (node.text != null && node.text!.isNotEmpty) {
            candidates.add(node.text!.trim());
          }
        }
      }

      // Pick the longest non-junk candidate
      String? bestCandidate;
      for (final t in candidates) {
        if (_isJunk(t)) continue;
        if (bestCandidate == null || t.length > bestCandidate.length) {
          bestCandidate = t;
        }
      }
      if (bestCandidate == null) return;

      final textToAnalyze = bestCandidate.length > 500
          ? bestCandidate.substring(0, 500)
          : bestCandidate;

      // Dedup — skip if we already analyzed this exact text
      if (_checkedTexts.contains(textToAnalyze)) return;
      _checkedTexts.add(textToAnalyze);
      if (_checkedTexts.length > 200) _checkedTexts.clear();

      _lastCallPerApp[packageName] = now;
      _analyzeText(textToAnalyze, packageName);
    });
  }

  String _getAppLabel(String packageName) {
    if (packageName.contains('whatsapp')) return 'WhatsApp';
    if (packageName.contains('instagram')) return 'Instagram';
    if (packageName.contains('telegram')) return 'Telegram';
    if (packageName.contains('gmail') || packageName.contains('.gm')) {
      return 'Gmail';
    }
    if (packageName.contains('outlook')) return 'Outlook';
    if (packageName.contains('yahoo')) return 'Yahoo Mail';
    if (packageName.contains('zoho')) return 'Zoho Mail';
    if (packageName.contains('signal')) return 'Signal';
    if (packageName.contains('mms') ||
        packageName.contains('messaging') ||
        packageName.contains('samsung')) return 'SMS';
    return packageName;
  }

  Future<void> _analyzeText(String text, String appName) async {
    final appLabel = _getAppLabel(appName);
    try {
      final response = await http.post(
        Uri.parse(apiUrl),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'text': text, 'app': appName}),
      ).timeout(const Duration(seconds: 8));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;

        // Use model's decision directly — no overrides
        final String risk       = data['risk'] as String? ?? 'LOW';
        final String category   = data['category'] as String? ?? '';
        final String reason     = data['reason'] as String? ?? '';
        final double confidence =
            (data['confidence'] as num?)?.toDouble() ?? 0.0;
        final scamProb    = data['scam_probability'];
        final bool lowConf = data['low_confidence'] as bool? ?? false;
        final List<String> patterns =
            (data['patterns_detected'] as List<dynamic>?)
                ?.map((e) => e.toString())
                .toList() ??
            [];
        final List<String> keywords =
            (data['model_keywords'] as List<dynamic>?)
                ?.map((e) => e.toString())
                .toList() ??
            [];
        final String? highlighted = data['highlighted_text'] as String?;

        final entry = {
          'risk': risk,
          'app': appLabel,
          'text': text,
          'confidence': confidence,
          'scam_prob': scamProb,
          'category': category,
          'reason': reason,
          'patterns': patterns,
          'keywords': keywords,
          'highlighted': highlighted,
          'low_confidence': lowConf,
        };

        _addLog(entry);

        // Alert when model says HIGH or MEDIUM — trust the model fully
        if (risk == 'HIGH' || risk == 'MEDIUM') {
          await _showNotification(
            risk: risk,
            appLabel: appLabel,
            category: category,
            reason: reason,
            confidence: confidence,
          );
          await _showOverlay(
            risk: risk,
            appLabel: appLabel,
            category: category,
            reason: reason,
            confidence: confidence,
          );
          if (mounted) {
            _showScamAlert(
              entry,
              risk == 'HIGH' ? Colors.red[900]! : Colors.orange[800]!,
            );
          }
        }
      }
    } on TimeoutException {
      // Backend unreachable — skip silently
    } catch (e) {
      _addLog({
        'risk': 'ERROR',
        'app': appLabel,
        'text': 'Network error: $e',
        'confidence': null,
        'category': null,
        'reason': null,
        'patterns': <String>[],
        'keywords': <String>[],
        'highlighted': null,
        'low_confidence': false,
      });
    }
  }

  void _showScamAlert(Map<String, dynamic> entry, Color color) {
    if (!mounted) return;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        backgroundColor: color,
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Row(children: [
          const Icon(Icons.block, color: Colors.white, size: 28),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '${entry['risk']} RISK DETECTED',
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 20,
                  fontWeight: FontWeight.bold),
            ),
          ),
        ]),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                _badge(entry['app'] as String? ?? '', Colors.white24),
                const SizedBox(width: 8),
                if ((entry['category'] as String?)?.isNotEmpty == true)
                  _badge(entry['category'] as String, Colors.white24),
              ]),
              const SizedBox(height: 12),
              const Icon(Icons.warning_amber_rounded,
                  color: Colors.yellow, size: 50),
              const SizedBox(height: 10),
              if (entry['confidence'] != null) ...[
                _alertRow('Confidence',
                    '${(entry['confidence'] as double).toStringAsFixed(1)}%'),
                if (entry['scam_prob'] != null)
                  _alertRow(
                      'Scam Probability', '${entry['scam_prob']}%'),
                if (entry['low_confidence'] == true)
                  const Padding(
                    padding: EdgeInsets.only(top: 4),
                    child: Text('⚠️ Low confidence prediction',
                        style: TextStyle(
                            color: Colors.yellow, fontSize: 12)),
                  ),
                const SizedBox(height: 10),
              ],
              Text(entry['reason'] as String? ?? '',
                  style: const TextStyle(
                      color: Colors.white, fontSize: 14)),
              if ((entry['patterns'] as List).isNotEmpty) ...[
                const SizedBox(height: 10),
                const Text('Patterns Detected:',
                    style: TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                        fontWeight: FontWeight.bold)),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: (entry['patterns'] as List)
                      .map((p) => _badge(p.toString(), Colors.white24))
                      .toList(),
                ),
              ],
              if ((entry['keywords'] as List).isNotEmpty) ...[
                const SizedBox(height: 10),
                const Text('Model Keywords:',
                    style: TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                        fontWeight: FontWeight.bold)),
                const SizedBox(height: 4),
                Text(
                  (entry['keywords'] as List).join(', '),
                  style: const TextStyle(
                      color: Colors.white60, fontSize: 12),
                ),
              ],
              const SizedBox(height: 12),
              const Text(
                'DO NOT share your OTP, password, or bank details!',
                style: TextStyle(
                    color: Colors.yellow,
                    fontSize: 13,
                    fontWeight: FontWeight.bold),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text(
              'I AM SAFE — DISMISS',
              style: TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }

  Widget _badge(String label, Color bg) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
            color: bg, borderRadius: BorderRadius.circular(6)),
        child: Text(label,
            style:
                const TextStyle(color: Colors.white, fontSize: 11)),
      );

  Widget _alertRow(String label, String value) => Padding(
        padding: const EdgeInsets.only(bottom: 2),
        child: Row(children: [
          Text('$label: ',
              style: const TextStyle(
                  color: Colors.white70, fontSize: 12)),
          Text(value,
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.bold)),
        ]),
      );

  Color _getRiskColor(String risk) {
    switch (risk) {
      case 'HIGH':   return Colors.red[900]!;
      case 'MEDIUM': return Colors.orange[800]!;
      case 'LOW':    return Colors.green[900]!;
      default:       return Colors.grey[800]!;
    }
  }

  String _getRiskEmoji(String risk) {
    switch (risk) {
      case 'HIGH':   return '🔴';
      case 'MEDIUM': return '🟡';
      case 'LOW':    return '🟢';
      case 'SYSTEM': return '✅';
      default:       return '⚠️';
    }
  }

  Widget _buildLogCard(Map<String, dynamic> log) {
    final risk       = log['risk'] as String? ?? 'LOW';
    final app        = log['app'] as String? ?? '';
    final text       = log['text'] as String? ?? '';
    final confidence = log['confidence'];
    final category   = log['category'] as String?;
    final reason     = log['reason'] as String?;
    final patterns   = log['patterns'] as List<dynamic>? ?? [];
    final keywords   = log['keywords'] as List<dynamic>? ?? [];
    final lowConf    = log['low_confidence'] as bool? ?? false;

    if (risk == 'SYSTEM') {
      return Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
            color: Colors.green[900],
            borderRadius: BorderRadius.circular(8)),
        child: Text('✅ $text',
            style:
                const TextStyle(color: Colors.white, fontSize: 13)),
      );
    }

    if (risk == 'ERROR') {
      return Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
            color: Colors.grey[850],
            borderRadius: BorderRadius.circular(8)),
        child: Text('⚠️ $text',
            style:
                const TextStyle(color: Colors.orange, fontSize: 13)),
      );
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
          color: _getRiskColor(risk),
          borderRadius: BorderRadius.circular(10)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header
          Padding(
            padding: const EdgeInsets.symmetric(
                horizontal: 12, vertical: 8),
            child: Row(children: [
              Text(
                '${_getRiskEmoji(risk)} $risk RISK',
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.bold),
              ),
              const SizedBox(width: 8),
              _badge(app, Colors.white24),
              if (confidence != null) ...[
                const Spacer(),
                Text(
                  '${(confidence as double).toStringAsFixed(1)}%',
                  style: const TextStyle(
                      color: Colors.white70, fontSize: 12),
                ),
              ],
            ]),
          ),
          // Category
          if (category?.isNotEmpty == true)
            Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: 12),
              child: Row(children: [
                const Icon(Icons.label_outline,
                    color: Colors.white70, size: 13),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    category!,
                    style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                        fontStyle: FontStyle.italic),
                  ),
                ),
              ]),
            ),
          // Reason
          if (reason?.isNotEmpty == true)
            Padding(
              padding: const EdgeInsets.symmetric(
                  horizontal: 12, vertical: 4),
              child: Text(reason!,
                  style: const TextStyle(
                      color: Colors.white, fontSize: 12)),
            ),
          // Text snippet
          Padding(
            padding:
                const EdgeInsets.symmetric(horizontal: 12),
            child: Text(
              '"${text.length > 120 ? '${text.substring(0, 120)}…' : text}"',
              style: const TextStyle(
                  color: Colors.white60,
                  fontSize: 11,
                  fontStyle: FontStyle.italic),
            ),
          ),
          // Patterns
          if (patterns.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(
                  left: 12, right: 12, top: 6),
              child: Wrap(
                spacing: 5,
                runSpacing: 4,
                children: patterns
                    .map((p) =>
                        _badge(p.toString(), Colors.white24))
                    .toList(),
              ),
            ),
          // Keywords
          if (keywords.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(
                  left: 12, right: 12, top: 4, bottom: 8),
              child: Text(
                'Keywords: ${keywords.join(', ')}',
                style: const TextStyle(
                    color: Colors.white54, fontSize: 10),
              ),
            ),
          // Low confidence warning
          if (lowConf)
            const Padding(
              padding: EdgeInsets.only(left: 12, bottom: 8),
              child: Text(
                '⚠️ Low confidence prediction',
                style: TextStyle(
                    color: Colors.yellow, fontSize: 11),
              ),
            ),
          const SizedBox(height: 4),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.grey[950],
      appBar: AppBar(
        backgroundColor: Colors.red[900],
        title: const Text(
          '🛡️ ScamShield',
          style: TextStyle(
              color: Colors.white,
              fontSize: 22,
              fontWeight: FontWeight.bold),
        ),
        actions: [
          IconButton(
            icon:
                const Icon(Icons.delete_outline, color: Colors.white),
            tooltip: 'Clear logs',
            onPressed: () => setState(() => _logs.clear()),
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            // Status card
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: _isProtectionOn
                    ? Colors.green[900]
                    : Colors.grey[800],
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(children: [
                Icon(
                  _isProtectionOn
                      ? Icons.shield
                      : Icons.shield_outlined,
                  color: _isProtectionOn
                      ? Colors.green
                      : Colors.grey,
                  size: 60,
                ),
                const SizedBox(height: 10),
                Text(
                  _isProtectionOn
                      ? 'PROTECTION ON'
                      : 'PROTECTION OFF',
                  style: TextStyle(
                      color: _isProtectionOn
                          ? Colors.green
                          : Colors.grey,
                      fontSize: 20,
                      fontWeight: FontWeight.bold),
                ),
                if (_isProtectionOn)
                  const Padding(
                    padding: EdgeInsets.only(top: 6),
                    child: Text(
                      'Monitoring: WhatsApp • Instagram • SMS • Email • Telegram',
                      style: TextStyle(
                          color: Colors.white54, fontSize: 11),
                      textAlign: TextAlign.center,
                    ),
                  ),
              ]),
            ),
            const SizedBox(height: 12),
            // Legend
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                _legendChip('🔴 HIGH', Colors.red[900]!),
                _legendChip('🟡 MEDIUM', Colors.orange[800]!),
                _legendChip('🟢 LOW', Colors.green[900]!),
              ],
            ),
            const SizedBox(height: 12),
            // Enable button
            if (!_isProtectionOn)
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: _requestPermissions,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.red[700],
                    padding: const EdgeInsets.all(16),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                  child: const Text(
                    'ENABLE PROTECTION',
                    style: TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.bold),
                  ),
                ),
              ),
            const SizedBox(height: 12),
            // Log header
            const Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Recent Activity:',
                style: TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.bold),
              ),
            ),
            const SizedBox(height: 8),
            // Log list
            Expanded(
              child: _logs.isEmpty
                  ? const Center(
                      child: Text(
                        'Monitoring for scams...',
                        style: TextStyle(
                            color: Colors.grey, fontSize: 16),
                      ),
                    )
                  : ListView.builder(
                      itemCount: _logs.length,
                      itemBuilder: (_, i) =>
                          _buildLogCard(_logs[i]),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _legendChip(String label, Color color) => Container(
        padding: const EdgeInsets.symmetric(
            horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(8)),
        child: Text(label,
            style: const TextStyle(
                color: Colors.white, fontSize: 12)),
      );
}