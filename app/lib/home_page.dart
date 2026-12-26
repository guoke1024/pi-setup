import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart' show TextInputAction, rootBundle;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'ssh_service.dart';

/// 一次 SSH 调用里抓取设备信息；各字段用 `@@key` 分段。
const _overviewScript = r'''
{
  echo '@@hostname'; hostname 2>/dev/null
  echo '@@os'; (. /etc/os-release 2>/dev/null && echo "$PRETTY_NAME")
  echo '@@kernel'; echo "$(uname -r) $(uname -m)"
  echo '@@uptime'; cut -d. -f1 /proc/uptime 2>/dev/null
  echo '@@model'; tr -d '\0' < /sys/firmware/devicetree/base/model 2>/dev/null; echo
  echo '@@mem'; free -m 2>/dev/null | awk '/Mem:/{print $2, $3}'
  echo '@@disk'; df -h / 2>/dev/null | awk 'NR==2{print $2, $3, $5}'
  echo '@@ip'; ip -4 -o addr show scope global 2>/dev/null | awk '{print $2, $4}'
  echo '@@dev'; nmcli -t -f DEVICE,STATE,CONNECTION device 2>/dev/null
}
''';

const _provisionScript = r'''
echo '@@count'; cat /var/lib/pi-setup/count 2>&1
echo '@@ssid'; cat /etc/pi-setup/ap_ssid 2>&1
echo '@@ap'; systemctl is-active pi-setup-ap.service 2>&1
echo '@@portal'; systemctl is-active pi-setup-portal.service 2>&1
echo '@@enabled'; systemctl is-enabled pi-setup-early.service pi-setup-boot.service 2>&1
echo '@@history'; tail -n 40 /var/lib/pi-setup/history.log 2>&1
''';

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.prefs});

  final SharedPreferences prefs;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final PiSshService _ssh = PiSshService();
  final TextEditingController _hostCtrl = TextEditingController();
  final TextEditingController _portCtrl = TextEditingController(text: '22');
  final TextEditingController _userCtrl = TextEditingController();
  final TextEditingController _passCtrl = TextEditingController();

  bool _obscure = true;
  bool _remember = false;
  bool _busy = false;
  String? _busyLabel;
  bool _connected = false;
  int _tab = 0;

  Map<String, String> _info = const {};
  List<String> _ips = const [];
  List<String> _dev = const [];
  Map<String, String> _prov = const {};

  @override
  void initState() {
    super.initState();
    final prefs = widget.prefs;
    _hostCtrl.text = prefs.getString('host') ?? '';
    _portCtrl.text = (prefs.getInt('port') ?? 22).toString();
    _userCtrl.text = prefs.getString('username') ?? '';
    _passCtrl.text = prefs.getString('password') ?? '';
    _remember = _passCtrl.text.isNotEmpty;
  }

  @override
  void dispose() {
    _ssh.disconnect();
    _hostCtrl.dispose();
    _portCtrl.dispose();
    _userCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // 基础工具
  // ---------------------------------------------------------------------------

  void _snack(String msg) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(SnackBar(content: Text(msg)));
  }

  String _humanError(Object e) {
    final s = e.toString().replaceFirst('Exception: ', '');
    if (e is TimeoutException || s.contains('TimeoutException')) {
      return '超时了：检查 IP、端口和网络（手机/电脑要和树莓派在同一个网络）';
    }
    if (s.contains('SocketException')) {
      return '连不上：$s';
    }
    if (s.contains('SSHAuthFailError') || s.contains('Auth fail')) {
      return '用户名或密码不对';
    }
    final lower = s.toLowerCase();
    if (lower.contains('hostkey') || lower.contains('host key')) {
      return '主机指纹和上次记录的不一致：若树莓派重装过系统，请到“设置”里清除该主机指纹后重试';
    }
    return s;
  }

  String get _hostKeyPrefKey => 'hostkey_${_hostCtrl.text.trim()}';

  Future<bool> _verifyHostKey(String type, String fingerprint) async {
    final prefs = widget.prefs;
    final stored = prefs.getString(_hostKeyPrefKey);
    if (stored == null) {
      await prefs.setString(_hostKeyPrefKey, '$type $fingerprint');
      return true;
    }
    return stored == '$type $fingerprint';
  }

  Map<String, String> _parseSections(String text) {
    final result = <String, String>{};
    String? key;
    final buf = <String>[];
    for (final line in const LineSplitter().convert(text)) {
      if (line.startsWith('@@')) {
        if (key != null) result[key] = buf.join('\n').trim();
        key = line.substring(2).trim();
        buf.clear();
      } else {
        buf.add(line);
      }
    }
    if (key != null) result[key] = buf.join('\n').trim();
    return result;
  }

  // ---------------------------------------------------------------------------
  // 连接 / 刷新
  // ---------------------------------------------------------------------------

  Future<void> _connect() async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    final host = _hostCtrl.text.trim();
    final port = int.tryParse(_portCtrl.text.trim()) ?? 22;
    final user = _userCtrl.text.trim();
    final pass = _passCtrl.text;
    if (host.isEmpty) {
      _snack('请先填写树莓派的 IP 地址');
      return;
    }
    if (user.isEmpty) {
      _snack('请先填写树莓派的用户名');
      return;
    }
    setState(() {
      _busy = true;
      _busyLabel = '正在连接 $host …';
    });
    try {
      await _ssh.connect(
        host: host,
        port: port,
        username: user,
        password: pass,
        hostKeyVerifier: _verifyHostKey,
      );
      final prefs = widget.prefs;
      await prefs.setString('host', host);
      await prefs.setInt('port', port);
      await prefs.setString('username', user);
      if (_remember) {
        await prefs.setString('password', pass);
      } else {
        await prefs.remove('password');
      }
      if (mounted) {
        setState(() {
          _connected = true;
          _tab = 0;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _busyLabel = null;
        });
        _snack('连接失败：${_humanError(e)}');
      }
      return;
    }
    if (mounted) {
      setState(() {
        _busy = false;
        _busyLabel = null;
      });
    }
    await _refreshAll();
  }

  Future<void> _refreshAll({bool spinner = true}) async {
    if (!_ssh.isConnected) return;
    if (spinner) {
      setState(() {
        _busy = true;
        _busyLabel = '正在读取状态…';
      });
    }
    try {
      final overview = await _ssh.run(_overviewScript);
      final o = _parseSections(overview.stdout);
      var prov = await _ssh.run(_provisionScript);
      if (prov.stdout.contains('Permission denied')) {
        prov = await _ssh.sudo(_provisionScript);
      }
      final p = _parseSections(prov.stdout);
      if (!mounted) return;
      setState(() {
        _info = o;
        _ips = (o['ip'] ?? '')
            .split('\n')
            .where((l) => l.trim().isNotEmpty)
            .toList();
        _dev = (o['dev'] ?? '')
            .split('\n')
            .where((l) => l.trim().isNotEmpty)
            .toList();
        _prov = p;
      });
    } catch (e) {
      if (mounted) _snack('读取状态失败：${_humanError(e)}');
    } finally {
      if (mounted && spinner) {
        setState(() {
          _busy = false;
          _busyLabel = null;
        });
      }
    }
  }

  Future<void> _disconnect() async {
    await _ssh.disconnect();
    if (!mounted) return;
    setState(() {
      _connected = false;
      _tab = 0;
      _info = const {};
      _ips = const [];
      _dev = const [];
      _prov = const {};
    });
  }

  /// 执行一个动作：显示进度、弹结果、完事刷新状态。
  Future<void> _action(String label, Future<String?> Function() body) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _busyLabel = label;
    });
    try {
      final msg = await body();
      if (mounted && msg != null && msg.isNotEmpty) _snack(msg);
    } catch (e) {
      if (mounted) _snack('操作失败：${_humanError(e)}');
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _busyLabel = null;
        });
      }
    }
    if (mounted && _ssh.isConnected) {
      await _refreshAll(spinner: false);
    }
  }

  // ---------------------------------------------------------------------------
  // 动作
  // ---------------------------------------------------------------------------

  Future<String?> _startHotspot() async {
    final r = await _ssh.sudo(
      'systemctl start pi-setup-ap.service pi-setup-portal.service',
    );
    if (!r.ok) return '启动失败：${r.combined}';
    return '配网热点已启动，用手机/电脑搜索上方的热点名连接即可';
  }

  Future<String?> _stopHotspot() async {
    final r = await _ssh.sudo(
      'systemctl stop pi-setup-portal.service pi-setup-ap.service',
    );
    if (!r.ok) return '停止失败：${r.combined}';
    return '配网热点已关闭';
  }

  Future<Uint8List> _bundleBytes() async {
    final data = await rootBundle.load('assets/pi-provision.tar.gz');
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  }

  Future<String?> _deployBundle({required bool uninstall}) async {
    final bytes = await _bundleBytes();
    await _ssh.upload(bytes, '/tmp/pi-provision.tar.gz');
    final script = uninstall ? 'uninstall.sh' : 'install.sh';
    final r = await _ssh.sudo(
      'rm -rf /tmp/pi-provision && tar -xzf /tmp/pi-provision.tar.gz -C /tmp '
      '&& bash /tmp/pi-provision/$script',
      timeout: const Duration(seconds: 420),
    );
    if (!r.ok) return '${uninstall ? '卸载' : '安装'}失败：${r.combined}';
    return uninstall ? '配网程序已卸载' : '配网程序安装 / 修复完成';
  }

  Future<void> _confirmUninstall() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('卸载配网程序？'),
        content: const Text('会停止热点和门户服务，并删除树莓派上的 pi-setup 脚本与开机服务；之后就不能用“断电触发配网”了。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('卸载'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _action('正在卸载配网程序…', () => _deployBundle(uninstall: true));
  }

  Future<String?> _reboot() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('重启树莓派？'),
        content: const Text('重启期间连接会断开，约 30–60 秒后可以重新连接。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('重启'),
          ),
        ],
      ),
    );
    if (ok != true) return null;
    try {
      await _ssh.sudo('systemctl reboot', timeout: const Duration(seconds: 10));
    } catch (_) {
      // 重启会让连接立刻断开，报错属正常。
    }
    await _ssh.disconnect();
    if (!mounted) return null;
    setState(() {
      _connected = false;
      _info = const {};
      _ips = const [];
      _dev = const [];
      _prov = const {};
    });
    return '已发送重启命令，稍等约 30 秒后重新连接';
  }

  Future<void> _forgetFingerprint() async {
    await widget.prefs.remove(_hostKeyPrefKey);
    if (!mounted) return;
    setState(() {});
    _snack('已清除该主机指纹，下次连接会重新记录');
  }

  // ---------------------------------------------------------------------------
  // 展示辅助
  // ---------------------------------------------------------------------------

  static String _fmtUptime(String? raw) {
    final s = int.tryParse((raw ?? '').trim()) ?? 0;
    if (s <= 0) return '—';
    final d = s ~/ 86400;
    final h = (s % 86400) ~/ 3600;
    final m = (s % 3600) ~/ 60;
    return [
      if (d > 0) '$d 天',
      if (h > 0) '$h 小时',
      '$m 分钟',
    ].join(' ');
  }

  static String _fmtMem(String? raw) {
    final parts = (raw ?? '').trim().split(RegExp(r'\s+'));
    if (parts.length < 2) return '—';
    return '已用 ${parts[1]} MB / 共 ${parts[0]} MB';
  }

  static String _fmtDisk(String? raw) {
    final parts = (raw ?? '').trim().split(RegExp(r'\s+'));
    if (parts.length < 3) return '—';
    return '已用 ${parts[1]} / 共 ${parts[0]}（${parts[2]}）';
  }

  static String _serviceLabel(String? raw) {
    final s = (raw ?? '').trim();
    switch (s) {
      case 'active':
        return '运行中';
      case 'inactive':
        return '未运行';
      case 'failed':
        return '失败';
      case 'activating':
        return '启动中';
      case 'deactivating':
        return '停止中';
      case '':
        return '—';
      default:
        return s;
    }
  }

  Widget _sectionTitle(String title) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, top: 4, bottom: 6),
      child: Text(
        title,
        style: Theme.of(context).textTheme.labelLarge?.copyWith(
              color: Theme.of(context).colorScheme.primary,
              fontWeight: FontWeight.w600,
            ),
      ),
    );
  }

  Widget _kvRow(String k, String? v) {
    final value = (v == null || v.trim().isEmpty) ? '—' : v.trim();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 84,
            child: Text(
              k,
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(child: Text(value)),
        ],
      ),
    );
  }

  Widget _kvRowLite(String k, String v) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 84,
            child: Text(
              k,
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(child: Text(v)),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 界面
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Pi Setup'),
            Text(
              _connected
                  ? '${_ssh.username ?? ''}@${_ssh.host ?? ''}:${_ssh.port}'
                  : '树莓派配网控制台',
              style: Theme.of(context).textTheme.labelSmall,
            ),
          ],
        ),
        actions: [
          if (_connected)
            IconButton(
              tooltip: '刷新状态',
              onPressed: _busy ? null : () => _refreshAll(),
              icon: const Icon(Icons.refresh),
            ),
        ],
      ),
      body: Column(
        children: [
          if (_busy) const LinearProgressIndicator(),
          if (_busy && _busyLabel != null && _connected)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 16),
              child: Text(
                _busyLabel!,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          Expanded(child: _connected ? _buildConnected() : _buildConnect()),
        ],
      ),
      bottomNavigationBar: _connected
          ? NavigationBar(
              selectedIndex: _tab,
              onDestinationSelected: (i) => setState(() => _tab = i),
              destinations: const [
                NavigationDestination(
                  icon: Icon(Icons.dashboard_outlined),
                  selectedIcon: Icon(Icons.dashboard),
                  label: '概览',
                ),
                NavigationDestination(
                  icon: Icon(Icons.wifi_tethering),
                  label: '配网',
                ),
                NavigationDestination(
                  icon: Icon(Icons.settings_outlined),
                  selectedIcon: Icon(Icons.settings),
                  label: '设置',
                ),
              ],
            )
          : null,
    );
  }

  Widget _buildConnect() {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 8),
              Icon(Icons.router_outlined, size: 56, color: scheme.primary),
              const SizedBox(height: 8),
              Text(
                '连接树莓派',
                textAlign: TextAlign.center,
                style: textTheme.headlineSmall,
              ),
              const SizedBox(height: 4),
              Text(
                '用 SSH 管理树莓派的配网热点，Windows 和手机都能用。',
                textAlign: TextAlign.center,
                style: textTheme.bodyMedium
                    ?.copyWith(color: scheme.onSurfaceVariant),
              ),
              const SizedBox(height: 20),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextField(
                        controller: _hostCtrl,
                        keyboardType: TextInputType.url,
                        textInputAction: TextInputAction.next,
                        decoration: const InputDecoration(
                          labelText: '树莓派 IP 地址',
                          hintText: '例如 192.168.137.16',
                          prefixIcon: Icon(Icons.lan_outlined),
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            flex: 3,
                            child: TextField(
                              controller: _userCtrl,
                              textInputAction: TextInputAction.next,
                              decoration: const InputDecoration(
                                labelText: '用户名',
                                hintText: 'pi',
                                prefixIcon: Icon(Icons.person_outline),
                                border: OutlineInputBorder(),
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            flex: 2,
                            child: TextField(
                              controller: _portCtrl,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: '端口',
                                border: OutlineInputBorder(),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _passCtrl,
                        obscureText: _obscure,
                        onSubmitted: (_) => _connect(),
                        decoration: InputDecoration(
                          labelText: '密码',
                          prefixIcon: const Icon(Icons.key_outlined),
                          border: const OutlineInputBorder(),
                          suffixIcon: IconButton(
                            tooltip: _obscure ? '显示密码' : '隐藏密码',
                            icon: Icon(
                              _obscure
                                  ? Icons.visibility_outlined
                                  : Icons.visibility_off_outlined,
                            ),
                            onPressed: () =>
                                setState(() => _obscure = !_obscure),
                          ),
                        ),
                      ),
                      CheckboxListTile(
                        value: _remember,
                        onChanged: (v) =>
                            setState(() => _remember = v ?? false),
                        title: const Text('记住密码（明文保存在本机）'),
                        controlAffinity: ListTileControlAffinity.leading,
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                      ),
                      const SizedBox(height: 4),
                      FilledButton.icon(
                        onPressed: _busy ? null : _connect,
                        icon: _busy
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.link),
                        label: Text(_busy ? (_busyLabel ?? '正在连接…') : '连接'),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('IP 怎么找？', style: textTheme.titleSmall),
                      const SizedBox(height: 8),
                      const Text('• 网线连电脑时，树莓派通常是 192.168.137.16（电脑以太网开“共享”后由系统分配）。'),
                      const SizedBox(height: 6),
                      const Text('• 树莓派连着 WiFi 时，用它在 WiFi 里的 IP（路由器设备列表里能看到）。'),
                      const SizedBox(height: 6),
                      const Text('• 用户名和密码是树莓派的 Linux 账号，不是这个应用的账号。'),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildConnected() {
    return IndexedStack(
      index: _tab,
      children: [_overviewTab(), _provisionTab(), _settingsTab()],
    );
  }

  // ---- 概览 ----

  Widget _overviewTab() {
    final info = _info;
    final prov = _prov;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _sectionTitle('设备'),
                Card(
                  child: Column(
                    children: [
                      _kvRow('主机名', info['hostname']),
                      _kvRow('型号', info['model']),
                      _kvRow('系统', info['os']),
                      _kvRow('内核', info['kernel']),
                      _kvRow('运行时间', _fmtUptime(info['uptime'])),
                      _kvRow('内存', _fmtMem(info['mem'])),
                      _kvRow('存储', _fmtDisk(info['disk'])),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                _sectionTitle('网络'),
                Card(
                  child: Column(
                    children: [
                      if (_ips.isEmpty)
                        const ListTile(
                          leading: Icon(Icons.wifi_off_outlined),
                          title: Text('没有读取到 IPv4 地址'),
                          subtitle: Text('检查网线 / WiFi 是否已连接'),
                        ),
                      for (final line in _ips) _ipTile(line),
                      if (_dev.isNotEmpty) ...[
                        const Divider(height: 1),
                        Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '连接状态',
                                style: Theme.of(context).textTheme.labelLarge,
                              ),
                              const SizedBox(height: 6),
                              for (final d in _dev)
                                Text(
                                  d.replaceAll(':', '  ·  '),
                                  style: const TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 12,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                _sectionTitle('配网程序'),
                Card(
                  child: Column(
                    children: [
                      _kvRow(
                        '热点名称',
                        (prov['ssid'] ?? '').isEmpty ? '—' : prov['ssid'],
                      ),
                      _kvRow(
                        '开机计数',
                        _fmtCount(prov['count']),
                      ),
                      _kvRow('热点服务', _serviceLabel(prov['ap'])),
                      _kvRow('门户服务', _serviceLabel(prov['portal'])),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                OutlinedButton.icon(
                  onPressed:
                      _busy ? null : () => setState(() => _tab = 1),
                  icon: const Icon(Icons.wifi_tethering),
                  label: const Text('去配网页面操作'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  String _fmtCount(String? raw) {
    final s = (raw ?? '').trim();
    if (s.isEmpty) return '—';
    final n = int.tryParse(s);
    if (n == null) return s;
    return '$n / 3';
  }

  Widget _ipTile(String line) {
    final parts = line.trim().split(RegExp(r'\s+'));
    final dev = parts.isNotEmpty ? parts[0] : '';
    final addr = parts.length > 1 ? parts.sublist(1).join(' ') : '';
    return ListTile(
      dense: true,
      leading: Icon(dev.startsWith('wlan') ? Icons.wifi : Icons.settings_ethernet),
      title: Text(addr),
      subtitle: Text(dev),
    );
  }

  // ---- 配网 ----

  Widget _provisionTab() {
    final prov = _prov;
    final scheme = Theme.of(context).colorScheme;
    final ssid = (prov['ssid'] ?? '').trim();
    final countText = (prov['count'] ?? '').trim();
    final countNum = int.tryParse(countText);
    final installed = countNum != null || ssid.isNotEmpty;
    final history = (prov['history'] ?? '').trim();
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.wifi_tethering, color: scheme.primary),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                installed ? '配网程序已安装' : '未检测到配网程序',
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        _kvRowLite('热点名称', ssid.isEmpty ? '—' : ssid),
                        _kvRowLite('开机计数', _fmtCount(countText)),
                        _kvRowLite('热点服务', _serviceLabel(prov['ap'])),
                        _kvRowLite('门户服务', _serviceLabel(prov['portal'])),
                        const SizedBox(height: 8),
                        Text(
                          '无网络自动开热点：开机后 60 秒内连不上任何 WiFi / 有线网络，会自动开出热点。\n'
                          '手动触发（已连网时重新配网）：上电 → 等绿灯开始闪烁后再等约 10 秒 → 拔电；重复两次，'
                          '第三次上电等约 15–20 秒。正常开机约 42 秒后计数清零。',
                          style: Theme.of(context)
                              .textTheme
                              .bodySmall
                              ?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: _busy
                            ? null
                            : () => _action('正在启动配网热点…', _startHotspot),
                        icon: const Icon(Icons.play_arrow),
                        label: const Text('启动热点'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _busy
                            ? null
                            : () => _action('正在关闭配网热点…', _stopHotspot),
                        icon: const Icon(Icons.stop),
                        label: const Text('关闭热点'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                FilledButton.tonalIcon(
                  onPressed: _busy
                      ? null
                      : () => _action(
                            '正在上传并安装配网程序…',
                            () => _deployBundle(uninstall: false),
                          ),
                  icon: const Icon(Icons.upload_file_outlined),
                  label: const Text('安装 / 修复配网程序'),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _confirmUninstall,
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('卸载配网程序'),
                ),
                const SizedBox(height: 16),
                _sectionTitle('最近活动记录（history.log）'),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: SizedBox(
                      height: 240,
                      width: double.infinity,
                      child: SingleChildScrollView(
                        child: SelectableText(
                          history.isEmpty ? '暂无记录' : history,
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  // ---- 设置 ----

  Widget _settingsTab() {
    final fp = widget.prefs.getString(_hostKeyPrefKey);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _sectionTitle('连接'),
                Card(
                  child: Column(
                    children: [
                      ListTile(
                        leading: const Icon(Icons.lan_outlined),
                        title: const Text('主机'),
                        subtitle: Text('${_ssh.host}:${_ssh.port}'),
                      ),
                      ListTile(
                        leading: const Icon(Icons.person_outline),
                        title: const Text('用户名'),
                        subtitle: Text(_ssh.username ?? ''),
                      ),
                      ListTile(
                        leading: const Icon(Icons.fingerprint),
                        title: const Text('主机指纹'),
                        subtitle: Text(fp ?? '尚未记录'),
                      ),
                      if (fp != null)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton.icon(
                              onPressed: _forgetFingerprint,
                              icon: const Icon(Icons.delete_sweep_outlined),
                              label: const Text('清除该主机指纹'),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton.tonalIcon(
                  onPressed:
                      _busy ? null : () => _action('正在重启树莓派…', _reboot),
                  icon: const Icon(Icons.restart_alt),
                  label: const Text('重启树莓派'),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _disconnect,
                  icon: const Icon(Icons.link_off),
                  label: const Text('断开连接'),
                ),
                const SizedBox(height: 16),
                _sectionTitle('关于'),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      'Pi Setup 控制台 v0.2.3\n\n'
                      '通过 SSH 管理树莓派上的配网程序（pi-provision）：查看状态、开关配网热点、安装或卸载配网脚本。\n\n'
                      '配网成功后树莓派会自动连接新 WiFi 并关闭热点；之后手机 / 电脑和树莓派连在同一个 WiFi 下就能再次用本应用连接。',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
