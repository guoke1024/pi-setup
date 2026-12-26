import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';

/// 一条远程命令的执行结果。
class PiCommandResult {
  const PiCommandResult(this.exitCode, this.stdout, this.stderr);

  final int exitCode;
  final String stdout;
  final String stderr;

  bool get ok => exitCode == 0;

  /// 合并输出，用于展示给用户。
  String get combined {
    final parts = <String>[
      if (stdout.trim().isNotEmpty) stdout.trim(),
      if (stderr.trim().isNotEmpty) stderr.trim(),
    ];
    return parts.join('\n');
  }
}

/// 主机指纹校验回调：返回 false 会中止连接。
/// [fingerprint] 形如 `SHA256:xxxx`。
typedef HostKeyVerifier = FutureOr<bool> Function(
  String type,
  String fingerprint,
);

/// 对树莓派的 SSH 封装：密码登录、执行命令、sudo、上传文件。
class PiSshService {
  SSHClient? _client;
  String? _password;

  String? host;
  int port = 22;
  String? username;

  bool get isConnected => _client != null && !_client!.isClosed;

  Future<void> connect({
    required String host,
    required int port,
    required String username,
    required String password,
    HostKeyVerifier? hostKeyVerifier,
    Duration timeout = const Duration(seconds: 12),
  }) async {
    await disconnect();
    final socket = await SSHSocket.connect(host, port, timeout: timeout);
    final client = SSHClient(
      socket,
      username: username,
      onPasswordRequest: () => password,
      onVerifyHostKey: (String type, Uint8List fingerprint) {
        if (hostKeyVerifier == null) return true;
        return hostKeyVerifier(
          type,
          utf8.decode(fingerprint, allowMalformed: true),
        );
      },
    );
    try {
      await client.authenticated.timeout(timeout);
    } catch (_) {
      try {
        await client.close();
      } catch (_) {}
      rethrow;
    }
    _client = client;
    _password = password;
    this.host = host;
    this.port = port;
    this.username = username;
  }

  /// 立即关闭连接。
  Future<void> disconnect() async {
    final client = _client;
    _client = null;
    _password = null;
    if (client != null) {
      try {
        await client.close();
      } catch (_) {}
    }
  }

  Future<PiCommandResult> run(
    String command, {
    Duration timeout = const Duration(seconds: 45),
  }) {
    return _runWithInput(command, null, timeout: timeout);
  }

  /// 以 root 执行（通过 stdin 把登录密码喂给 `sudo -S`）。
  Future<PiCommandResult> sudo(
    String command, {
    Duration timeout = const Duration(seconds: 180),
  }) {
    final password = _password ?? '';
    final wrapped = "sudo -S -p '' bash -c ${shellQuote(command)}";
    return _runWithInput(wrapped, '$password\n', timeout: timeout);
  }

  Future<PiCommandResult> _runWithInput(
    String command,
    String? input, {
    required Duration timeout,
  }) async {
    final client = _client;
    if (client == null || client.isClosed) {
      throw StateError('与树莓派的连接已断开');
    }
    final session = await client.execute(command);
    final outFuture = utf8.decoder.bind(session.stdout).join();
    final errFuture = utf8.decoder.bind(session.stderr).join();
    if (input != null) {
      try {
        session.stdin.add(Uint8List.fromList(utf8.encode(input)));
      } catch (_) {}
    }
    try {
      await session.done.timeout(timeout);
    } on TimeoutException {
      try {
        await session.stdin.close();
      } catch (_) {}
      rethrow;
    }
    final out = await outFuture.timeout(
      const Duration(seconds: 5),
      onTimeout: () => '',
    );
    final err = await errFuture.timeout(
      const Duration(seconds: 5),
      onTimeout: () => '',
    );
    return PiCommandResult(session.exitCode ?? -1, out, err);
  }

  /// 通过 SFTP 把字节写到树莓派的 [remotePath]（覆盖写）。
  Future<void> upload(Uint8List bytes, String remotePath) async {
    final client = _client;
    if (client == null || client.isClosed) {
      throw StateError('与树莓派的连接已断开');
    }
    final sftp = await client.sftp();
    try {
      final file = await sftp.open(
        remotePath,
        mode: SftpFileOpenMode.write |
            SftpFileOpenMode.create |
            SftpFileOpenMode.truncate,
      );
      await file.writeBytes(bytes);
      await file.close();
    } finally {
      try {
        await sftp.close();
      } catch (_) {}
    }
  }
}

/// 单引号 shell 转义。
String shellQuote(String s) => "'${s.replaceAll("'", "'\"'\"'")}'";
