import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'dart:async';
import 'dart:io' show Platform;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'api_service.dart';

// AdMob test IDs – replace with your real ad unit IDs before publishing
const String bannerAdUnitIdAndroid = 'ca-app-pub-3940256099942544/6300978111';
const String bannerAdUnitIdIOS = 'ca-app-pub-3940256099942544/2934735716';

class HomePage extends StatefulWidget {
  final VoidCallback toggleTheme;
  const HomePage({Key? key, required this.toggleTheme}) : super(key: key);
  @override
  _HomePageState createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with SingleTickerProviderStateMixin {
  final ApiService api = ApiService();
  String? _currentEmail;
  List<Map<String, dynamic>> _inbox = [];
  List<Map<String, dynamic>> _filteredInbox = [];
  bool _loading = true;
  bool _inboxLoading = false;
  final TextEditingController _searchController = TextEditingController();
  StreamSubscription? _sseSubscription;
  Timer? _undoTimer;
  Timer? _autoRefreshTimer;
  Timer? _countdownTimer;
  int _countdown = 10;
  bool _copyAnimating = false;
  bool _sseConnected = false;

  // Ad banners (mobile only)
  BannerAd? _topBanner;
  BannerAd? _midBannerLeft;
  BannerAd? _midBannerRight;
  BannerAd? _bottomBanner;

  late AnimationController _spinController;

  @override
  void initState() {
    super.initState();
    _spinController = AnimationController(vsync: this, duration: const Duration(seconds: 1));
    _spinController.repeat();
    _initSession();
    _searchController.addListener(_filterEmails);
    _startAutoRefresh();
    if (!kIsWeb) _createAllAds();
  }

  // --------------- Auto‑refresh countdown ---------------
  void _startAutoRefresh() {
    _autoRefreshTimer?.cancel();
    _countdownTimer?.cancel();
    _countdown = 10;
    _autoRefreshTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      _loadInbox();
      _resetCountdown();
    });
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_countdown > 1) {
        _countdown--;
        if (mounted) setState(() {});
      } else {
        _countdown = 10;
        if (mounted) setState(() {});
      }
    });
  }

  void _resetCountdown() {
    _countdown = 10;
    if (mounted) setState(() {});
  }

  // --------------- Session & data ---------------
  Future<void> _initSession() async {
    try {
      final status = await api.getStatus();
      if (!mounted) return;
      if (status['email'] != null) {
        _currentEmail = status['email'];
        await _loadInbox();
        _connectSSE(status['token'] as String);
      } else {
        await _createNewAddress();
      }
    } catch (e) {
      _showError('Failed to connect to server');
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadInbox() async {
    setState(() => _inboxLoading = true);
    try {
      final inbox = await api.getInbox();
      if (!mounted) return;
      setState(() {
        _inbox = inbox;
        _filteredInbox = List.from(inbox);
        _loading = false;
        _inboxLoading = false;
      });
    } catch (e) {
      _showError('Failed to load inbox');
      if (mounted) setState(() => _inboxLoading = false);
    }
  }

  Future<void> _createNewAddress() async {
    try {
      final result = await api.createNewAddress();
      if (!mounted) return;
      setState(() {
        _currentEmail = result['email'];
        _inbox.clear();
        _filteredInbox.clear();
        _loading = false;
      });
      _showSnackBar('New address created');
      _connectSSE(result['token'] as String);
    } catch (e) {
      _showError('Failed to create address');
    }
  }

  void _filterEmails() {
    final query = _searchController.text.toLowerCase();
    setState(() {
      _filteredInbox = _inbox.where((email) {
        final from = (email['from'] ?? '').toLowerCase();
        final subject = (email['subject'] ?? '').toLowerCase();
        return from.contains(query) || subject.contains(query);
      }).toList();
    });
  }

  void _connectSSE(String token) {
    _sseSubscription?.cancel();
    setState(() => _sseConnected = false);
    final stream = api.connectToInboxStream(token);
    _sseSubscription = stream.listen((event) {
      setState(() => _sseConnected = true);
      if (mounted) _loadInbox();
    }, onError: (_) {
      if (mounted) setState(() => _sseConnected = false);
    });
    Future.delayed(const Duration(seconds: 2), () {
      if (mounted) setState(() => _sseConnected = true);
    });
  }

  // --------------- Actions ---------------
  Future<void> _deleteMessage(String id) async {
    await api.deleteMessage(id);
    if (mounted) _loadInbox();
  }

  Future<void> _deleteAll() async {
    final confirmed = await _showConfirmDialog('Delete ALL messages in this inbox?', 'This cannot be undone.');
    if (confirmed == true) {
      await api.deleteAllMessages();
      if (mounted) {
        _loadInbox();
        _showSnackBar('All messages deleted');
      }
    }
  }

  void _copyEmail() {
    if (_currentEmail != null) {
      Clipboard.setData(ClipboardData(text: _currentEmail!));
      setState(() => _copyAnimating = true);
      _showSnackBar('📋 Email copied');
      Future.delayed(const Duration(seconds: 2), () {
        if (mounted) setState(() => _copyAnimating = false);
      });
    } else {
      _showSnackBar('No email address yet');
    }
  }

  // --------------- Undo delete ---------------
  void _handleDeleteWithUndo(String msgId) {
    _showSnackBar('Message deleted', onUndo: () {
      _undoTimer?.cancel();
      if (mounted) _loadInbox();
    });
    _undoTimer = Timer(const Duration(seconds: 5), () {
      if (mounted) _deleteMessage(msgId);
    });
  }

  // --------------- Dialogs & toasts ---------------
  void _showSnackBar(String message, {VoidCallback? onUndo}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            Expanded(child: Text(message)),
            if (onUndo != null)
              TextButton(
                onPressed: onUndo,
                child: const Text('Undo', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
              ),
          ],
        ),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(60)),
        backgroundColor: const Color(0xFF1E293B),
        duration: Duration(seconds: onUndo != null ? 5 : 2),
      ),
    );
  }

  void _showError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message, style: const TextStyle(color: Colors.white)),
        backgroundColor: Colors.red,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(60)),
      ),
    );
  }

  Future<bool?> _showConfirmDialog(String title, String content) async {
    if (!mounted) return null;
    return showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: Text(title, textAlign: TextAlign.center),
        content: Text(content, textAlign: TextAlign.center),
        actionsAlignment: MainAxisAlignment.center,
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.pop(context, false),
            style: OutlinedButton.styleFrom(shape: const StadiumBorder()),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFEF4444),
              foregroundColor: Colors.white,
              shape: const StadiumBorder(),
            ),
            child: const Text('Confirm'),
          ),
        ],
      ),
    );
  }

  // --------------- Open email detail ---------------
  void _openEmailDetail(Map<String, dynamic> emailMeta) async {
    try {
      final detail = await api.getMessageDetail(emailMeta['id'] as String);
      if (!mounted) return;
      Navigator.push(
        context,
        MaterialPageRoute(builder: (context) => EmailDetailPage(email: detail)),
      );
    } catch (e) {
      _showError('Failed to load message');
    }
  }

  // --------------- AdMob (mobile only) ---------------
  void _createAllAds() {
    _topBanner = _createBannerAd();
    _midBannerLeft = _createBannerAd(size: AdSize.mediumRectangle);
    _midBannerRight = _createBannerAd(size: AdSize.mediumRectangle);
    _bottomBanner = _createBannerAd();
  }

  BannerAd _createBannerAd({AdSize size = AdSize.banner}) {
    return BannerAd(
      adUnitId: Platform.isIOS ? bannerAdUnitIdIOS : bannerAdUnitIdAndroid,
      size: size,
      request: const AdRequest(),
      listener: BannerAdListener(
        onAdLoaded: (ad) => setState(() {}),
        onAdFailedToLoad: (ad, error) => ad.dispose(),
      ),
    )..load();
  }

  // --------------- Build ---------------
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final unreadCount = _inbox.where((m) => m['read'] == false).length;

    return Scaffold(
      backgroundColor: isDark ? const Color(0xFF0B1120) : const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: isDark ? const Color(0xFF1E293B) : const Color(0xFF2563EB),
        elevation: 0,
        title: Row(
          children: [
            const Icon(Icons.email_outlined, size: 26),
            const SizedBox(width: 10),
            const Text('TempMail', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 22)),
          ],
        ),
        actions: [
          IconButton(
            icon: Icon(isDark ? Icons.light_mode : Icons.dark_mode),
            onPressed: widget.toggleTheme,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              child: Column(
                children: [
                  const SizedBox(height: 12),
                  _adWidget(_topBanner, height: 50),
                  const SizedBox(height: 16),
                  _buildEmailCard(isDark),
                  const SizedBox(height: 16),
                  _buildInboxCard(isDark, unreadCount),
                  const SizedBox(height: 16),
                  _buildMidAdsRow(),
                  const SizedBox(height: 16),
                  _adWidget(_bottomBanner, height: 50),
                  const SizedBox(height: 40),
                ],
              ),
            ),
    );
  }

  // --------------- Ad widget helper ---------------
  Widget _adWidget(BannerAd? ad, {double height = 50}) {
    if (!kIsWeb && ad != null) {
      return SizedBox(width: double.infinity, height: height, child: AdWidget(ad: ad));
    }
    return Container(
      width: double.infinity,
      height: height,
      margin: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(
        color: Colors.grey[300],
        borderRadius: BorderRadius.circular(12),
      ),
      child: const Center(
        child: Text('Ad Space', style: TextStyle(color: Colors.grey, fontWeight: FontWeight.w500)),
      ),
    );
  }

  Widget _buildMidAdsRow() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          Expanded(child: _adWidget(_midBannerLeft, height: 250)),
          const SizedBox(width: 12),
          Expanded(child: _adWidget(_midBannerRight, height: 250)),
        ],
      ),
    );
  }

  // --------------- Email card ---------------
  Widget _buildEmailCard(bool isDark) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: isDark ? Colors.black26 : Colors.black.withOpacity(0.05),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Badge with spinning icon
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            decoration: BoxDecoration(
              color: const Color(0xFFDBEAFE),
              borderRadius: BorderRadius.circular(100),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                RotationTransition(
                  turns: _spinController,
                  child: const Icon(Icons.sync, size: 14, color: Color(0xFF1E40AF)),
                ),
                const SizedBox(width: 6),
                const Text('Auto‑refresh 10s',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: Color(0xFF1E40AF))),
              ],
            ),
          ),
          const SizedBox(height: 20),
          // Address row
          Row(
            children: [
              Expanded(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF334155) : const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(60),
                    border: Border.all(color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
                  ),
                  child: Text(
                    _currentEmail ?? '—',
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              SizedBox(
                height: 48,
                child: OutlinedButton.icon(
                  onPressed: _copyEmail,
                  icon: Icon(_copyAnimating ? Icons.check : Icons.copy, size: 18),
                  label: const Text('Copy'),
                  style: OutlinedButton.styleFrom(
                    shape: const StadiumBorder(),
                    foregroundColor: _copyAnimating ? const Color(0xFF10B981) : null,
                    side: BorderSide(color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          // Action buttons
          Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: () async {
                    final confirmed = await _showConfirmDialog(
                      'Generate a new email address?',
                      'Current inbox will be erased permanently.',
                    );
                    if (confirmed == true) await _createNewAddress();
                  },
                  icon: const Icon(Icons.add_circle_outline, size: 18),
                  label: const Text('New Address'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF2563EB),
                    foregroundColor: Colors.white,
                    shape: const StadiumBorder(),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: _deleteAll,
                  icon: const Icon(Icons.delete_outline, size: 18),
                  label: const Text('Delete All'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFEF4444),
                    foregroundColor: Colors.white,
                    shape: const StadiumBorder(),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // --------------- Inbox card ---------------
  Widget _buildInboxCard(bool isDark, int unreadCount) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: isDark ? Colors.black26 : Colors.black.withOpacity(0.05),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Inbox header with connection dot
          Row(
            children: [
              const Icon(Icons.inbox, size: 22, color: Color(0xFF2563EB)),
              const SizedBox(width: 10),
              const Text('Inbox', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 20)),
              if (unreadCount > 0) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEF4444),
                    borderRadius: BorderRadius.circular(30),
                  ),
                  child: Text(
                    '$unreadCount',
                    style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
              const Spacer(),
              Container(
                width: 8, height: 8,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: _sseConnected ? const Color(0xFF10B981) : const Color(0xFFEF4444),
                ),
              ),
              const SizedBox(width: 6),
              Text(_sseConnected ? 'Live' : 'Offline',
                  style: TextStyle(fontSize: 12, color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569))),
              const SizedBox(width: 8),
              GestureDetector(
                onTap: () {
                  _loadInbox();
                  _resetCountdown();
                  _showSnackBar('Refreshing…');
                },
                child: Icon(Icons.refresh, size: 18, color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569)),
              ),
            ],
          ),
          const SizedBox(height: 12),
          // Search bar
          TextField(
            controller: _searchController,
            decoration: InputDecoration(
              hintText: 'Search by sender or subject',
              prefixIcon: const Icon(Icons.search, size: 20),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              contentPadding: const EdgeInsets.symmetric(vertical: 10),
              filled: true,
              fillColor: isDark ? const Color(0xFF334155) : const Color(0xFFF1F5F9),
            ),
          ),
          const SizedBox(height: 16),
          // Inbox content
          if (_inboxLoading)
            _buildSkeletonLoader()
          else if (_filteredInbox.isEmpty)
            _buildEmptyState()
          else
            ..._filteredInbox.map((email) => _buildEmailItem(email, isDark)),
        ],
      ),
    );
  }

  Widget _buildSkeletonLoader() {
    return Column(
      children: List.generate(3, (index) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.grey[300],
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              Container(width: 10, height: 10, decoration: BoxDecoration(color: Colors.grey[400], shape: BoxShape.circle)),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(height: 12, width: double.infinity, color: Colors.grey[400]),
                    const SizedBox(height: 8),
                    Container(height: 8, width: 100, color: Colors.grey[400]),
                  ],
                ),
              ),
            ],
          ),
        ),
      )),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 60),
        child: Column(
          children: [
            Icon(Icons.mail_outline, size: 64, color: Colors.grey[400]),
            const SizedBox(height: 16),
            const Text('📭 Inbox empty',
                style: TextStyle(fontSize: 19, fontWeight: FontWeight.w500, color: Color(0xFF475569))),
            const SizedBox(height: 8),
            Text('Send an email to your temporary address\nand it will appear here automatically.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: Colors.grey[500])),
          ],
        ),
      ),
    );
  }

  Widget _buildEmailItem(Map<String, dynamic> email, bool isDark) {
    final isRead = email['read'] == true;
    final hasOtp = email['otp_detected'] == true;
    final from = email['from'] ?? '';
    final subject = email['subject'] ?? '';
    final timestamp = email['timestamp'] as int? ?? 0;
    final timeAgo = DateFormat.yMMMd().add_jm().format(
          DateTime.fromMillisecondsSinceEpoch(timestamp * 1000),
        );

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () => _openEmailDetail(email),
          borderRadius: BorderRadius.circular(12),
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF1E293B) : Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: isDark ? const Color(0xFF334155) : const Color(0xFFEEF2F8)),
            ),
            child: Row(
              children: [
                if (!isRead)
                  Container(
                    width: 10,
                    height: 10,
                    decoration: const BoxDecoration(color: Color(0xFF2563EB), shape: BoxShape.circle),
                  ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(from,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                          ),
                          if (hasOtp)
                            Container(
                              margin: const EdgeInsets.only(left: 8),
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                color: const Color(0xFFD1FAE5),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: const Text('OTP',
                                  style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: Color(0xFF065F46))),
                            ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(subject,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 13, color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569))),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Icon(Icons.access_time, size: 12, color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF7A8FAA)),
                          const SizedBox(width: 4),
                          Text(timeAgo,
                              style: TextStyle(fontSize: 11, color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF7A8FAA))),
                        ],
                      ),
                    ],
                  ),
                ),
                Row(
                  children: [
                    GestureDetector(
                      onTap: () => _openEmailDetail(email),
                      child: const Padding(
                        padding: EdgeInsets.all(6),
                        child: Icon(Icons.mark_email_unread_outlined, size: 20, color: Color(0xFF8AA0BC)),
                      ),
                    ),
                    const SizedBox(width: 4),
                    GestureDetector(
                      onTap: () => _handleDeleteWithUndo(email['id'] as String),
                      child: const Padding(
                        padding: EdgeInsets.all(6),
                        child: Icon(Icons.delete_outline, size: 20, color: Color(0xFF8AA0BC)),
                      ),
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

  @override
  void dispose() {
    _spinController.dispose();
    _searchController.dispose();
    _sseSubscription?.cancel();
    _autoRefreshTimer?.cancel();
    _countdownTimer?.cancel();
    _undoTimer?.cancel();
    _topBanner?.dispose();
    _midBannerLeft?.dispose();
    _midBannerRight?.dispose();
    _bottomBanner?.dispose();
    api.dispose();
    super.dispose();
  }
}

// --------------- Email Detail Page ---------------
class EmailDetailPage extends StatelessWidget {
  final Map<String, dynamic> email;
  const EmailDetailPage({Key? key, required this.email}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final from = email['from'] ?? '';
    final subject = email['subject'] ?? '';
    final date = email['date'] as int?;
    final body = email['body'] ?? '';
    final otpDetected = email['otp_detected'] == true;
    final otpCode = email['otp_code'] as String?;
    final dateStr = date != null
        ? DateFormat.yMMMd().add_jm().format(DateTime.fromMillisecondsSinceEpoch(date * 1000))
        : 'Unknown';

    return Scaffold(
      backgroundColor: isDark ? const Color(0xFF0B1120) : const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: isDark ? const Color(0xFF1E293B) : const Color(0xFF2563EB),
        elevation: 0,
        title: Text(subject.isEmpty ? '(no subject)' : subject, style: const TextStyle(fontSize: 18)),
        actions: [
          if (otpDetected && otpCode != null)
            IconButton(
              icon: const Icon(Icons.copy),
              tooltip: 'Copy OTP',
              onPressed: () {
                Clipboard.setData(ClipboardData(text: otpCode));
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('OTP copied!'), behavior: SnackBarBehavior.floating),
                );
              },
            ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('From:', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                      Text(from, style: const TextStyle(fontSize: 14, color: Color(0xFF475569))),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    const Text('Date:', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                    Text(dateStr, style: const TextStyle(fontSize: 14, color: Color(0xFF475569))),
                  ],
                ),
              ],
            ),
            const Divider(height: 32),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF334155) : const Color(0xFFF1F5F9),
                borderRadius: BorderRadius.circular(12),
              ),
              child: SelectableText(
                body.isEmpty ? '(No content)' : body,
                style: const TextStyle(fontSize: 14, height: 1.6),
              ),
            ),
            if (otpDetected && otpCode != null) ...[
              const SizedBox(height: 16),
              Center(
                child: ElevatedButton.icon(
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: otpCode));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('OTP copied!'), behavior: SnackBarBehavior.floating),
                    );
                  },
                  icon: const Icon(Icons.copy, size: 18),
                  label: Text('Copy OTP ($otpCode)'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF2563EB),
                    foregroundColor: Colors.white,
                    shape: const StadiumBorder(),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}