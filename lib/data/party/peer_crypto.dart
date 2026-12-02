import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:pointycastle/export.dart';

/// Real end-to-end encryption primitives for Private Friends & Watch Together:
/// ECDH P-256 (`secp256r1`) key agreement + HKDF-SHA256 + AES-256-GCM authenticated encryption.
class PeerKeyPair {
  const PeerKeyPair({required this.privateKey, required this.publicKey});

  /// 32-byte big-endian P-256 private scalar.
  final Uint8List privateKey;

  /// 33-byte SEC1 compressed P-256 public point.
  final Uint8List publicKey;

  String get publicKeyB64 => base64UrlEncode(publicKey).replaceAll('=', '');
  String get privateKeyB64 => base64UrlEncode(privateKey).replaceAll('=', '');

  /// Stable short peer ID derived from the public key.
  String get peerId => PeerCrypto.peerIdFromPublicKey(publicKey);

  /// Personal inbox topic for receiving encrypted friend requests.
  String get inboxTopic => PeerCrypto.inboxTopicForPublicKey(publicKey);

  static PeerKeyPair? fromBase64(String? privB64, String? pubB64) {
    if (privB64 == null || pubB64 == null || privB64.isEmpty || pubB64.isEmpty) return null;
    try {
      final priv = PeerCrypto.decodeBase64Url(privB64);
      final pub = PeerCrypto.decodeBase64Url(pubB64);
      if (priv.length != 32 || pub.length != 33) return null;
      // Validate curve point
      if (PeerCrypto._decodePoint(pub) == null) return null;
      return PeerKeyPair(privateKey: priv, publicKey: pub);
    } catch (_) {
      return null;
    }
  }
}

class ParsedFriendCode {
  const ParsedFriendCode({required this.name, required this.publicKey});

  final String name;
  final Uint8List publicKey;

  String get peerId => PeerCrypto.peerIdFromPublicKey(publicKey);
  String get publicKeyB64 => base64UrlEncode(publicKey).replaceAll('=', '');
  String get inboxTopic => PeerCrypto.inboxTopicForPublicKey(publicKey);
}

class PeerCrypto {
  static final _domain = ECCurve_secp256r1();
  static final _random = Random.secure();

  static const _codePrefix = 'VYSE-F1-';

  static Uint8List decodeBase64Url(String raw) {
    final normalized = base64Url.normalize(raw.trim());
    return Uint8List.fromList(base64Url.decode(normalized));
  }

  static String encodeBase64Url(List<int> bytes) => base64UrlEncode(bytes).replaceAll('=', '');

  static Uint8List randomBytes(int length) {
    final out = Uint8List(length);
    for (var i = 0; i < length; i++) {
      out[i] = _random.nextInt(256);
    }
    return out;
  }

  static BigInt _bytesToBigInt(Uint8List bytes) {
    var result = BigInt.zero;
    for (final b in bytes) {
      result = (result << 8) | BigInt.from(b);
    }
    return result;
  }

  static Uint8List _bigIntToBytes(BigInt value, int length) {
    final out = Uint8List(length);
    var v = value;
    for (var i = length - 1; i >= 0; i--) {
      out[i] = (v & BigInt.from(0xff)).toInt();
      v = v >> 8;
    }
    return out;
  }

  static ECPoint? _decodePoint(Uint8List encoded) {
    try {
      final point = _domain.curve.decodePoint(encoded);
      if (point == null || point.isInfinity) return null;
      return point;
    } catch (_) {
      return null;
    }
  }

  /// Generates a fresh P-256 ECDH keypair using a CSPRNG.
  static PeerKeyPair generateKeyPair() {
    final nMinusOne = _domain.n - BigInt.one;
    final raw = _bytesToBigInt(randomBytes(32));
    final d = (raw % nMinusOne) + BigInt.one;
    final q = (_domain.G * d)!;
    final privBytes = _bigIntToBytes(d, 32);
    final pubBytes = Uint8List.fromList(q.getEncoded(true));
    return PeerKeyPair(privateKey: privBytes, publicKey: pubBytes);
  }

  /// Derives a 32-byte shared secret via ECDH P-256 (`d_self * Q_peer`).
  static Uint8List sharedSecret(Uint8List myPrivateKey, Uint8List peerPublicKey) {
    final d = _bytesToBigInt(myPrivateKey);
    final q = _decodePoint(peerPublicKey);
    if (q == null) throw ArgumentError('Invalid peer public key');
    final shared = q * d;
    if (shared == null || shared.isInfinity || shared.x == null) {
      throw StateError('Invalid ECDH shared point');
    }
    return _bigIntToBytes(shared.x!.toBigInteger()!, 32);
  }

  static Uint8List _hkdfSha256(Uint8List ikm, String info, {String salt = 'vysetv-peer-v1'}) {
    final prk = crypto.Hmac(crypto.sha256, utf8.encode(salt)).convert(ikm).bytes;
    final okm = crypto.Hmac(crypto.sha256, prk).convert([...utf8.encode(info), 1]).bytes;
    return Uint8List.fromList(okm);
  }

  /// Derives the 32-byte AES-256-GCM symmetric key shared between two friends.
  static Uint8List deriveSharedAesKey(Uint8List myPrivateKey, Uint8List peerPublicKey) {
    final secret = sharedSecret(myPrivateKey, peerPublicKey);
    return _hkdfSha256(secret, 'vyse-friend-aes256gcm-v1');
  }

  /// Derives a 128-bit opaque relay topic known only to the two friends.
  static String derivePairTopic(Uint8List myPrivateKey, Uint8List peerPublicKey) {
    final secret = sharedSecret(myPrivateKey, peerPublicKey);
    final digest = _hkdfSha256(secret, 'vyse-friend-topic-v1');
    final hex = [for (final b in digest.take(16)) b.toRadixString(16).padLeft(2, '0')].join();
    return 'vyse_p_$hex';
  }

  /// Stable 16-char peer ID derived from a compressed public key.
  static String peerIdFromPublicKey(Uint8List publicKey) {
    final h = crypto.sha256.convert(publicKey).toString();
    return h.substring(0, 16);
  }

  /// Personal inbox topic for receiving encrypted friend requests.
  static String inboxTopicForPublicKey(Uint8List publicKey) {
    final h = crypto.sha256.convert([...utf8.encode('vyse-inbox-v1:'), ...publicKey]).toString();
    return 'vyse_in_${h.substring(0, 24)}';
  }

  /// Short symmetric safety code (identical on both friends' devices) for optional verification.
  static String safetyCode(Uint8List pubA, Uint8List pubB) {
    final aHex = encodeBase64Url(pubA);
    final bHex = encodeBase64Url(pubB);
    final ordered = aHex.compareTo(bHex) <= 0 ? [...pubA, ...pubB] : [...pubB, ...pubA];
    final h = crypto.sha256.convert(ordered).toString().toUpperCase();
    return '${h.substring(0, 4)}-${h.substring(4, 8)}';
  }

  /// Encrypts UTF-8 JSON with AES-256-GCM (fresh 12-byte nonce + 128-bit auth tag).
  /// Wire format: `base64url(nonce[12] || ciphertext || tag[16])`.
  static String encryptJson(Map<String, dynamic> payload, Uint8List aesKey) {
    final nonce = randomBytes(12);
    final plaintext = Uint8List.fromList(utf8.encode(jsonEncode(payload)));
    final cipher = GCMBlockCipher(AESEngine())
      ..init(true, AEADParameters(KeyParameter(aesKey), 128, nonce, Uint8List(0)));
    final sealed = cipher.process(plaintext);
    final out = Uint8List(12 + sealed.length)
      ..setRange(0, 12, nonce)
      ..setRange(12, 12 + sealed.length, sealed);
    return encodeBase64Url(out);
  }

  /// Decrypts and authenticates an AES-256-GCM payload; returns `null` if tampered or wrong key.
  static Map<String, dynamic>? decryptJson(String encoded, Uint8List aesKey) {
    try {
      final raw = decodeBase64Url(encoded);
      if (raw.length < 12 + 16) return null;
      final nonce = raw.sublist(0, 12);
      final sealed = raw.sublist(12);
      final cipher = GCMBlockCipher(AESEngine())
        ..init(false, AEADParameters(KeyParameter(aesKey), 128, nonce, Uint8List(0)));
      final plain = cipher.process(sealed);
      final decoded = jsonDecode(utf8.decode(plain));
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  /// Encodes a shareable Friend Code containing display name + compressed P-256 public key.
  static String encodeFriendCode({required String name, required Uint8List publicKey}) {
    final cleanName = name.trim().isEmpty ? 'VyseTV User' : name.trim();
    final json = jsonEncode({'n': cleanName, 'k': encodeBase64Url(publicKey)});
    return '$_codePrefix${encodeBase64Url(utf8.encode(json))}';
  }

  /// Decodes and validates a `VYSE-F1-...` Friend Code.
  static ParsedFriendCode? parseFriendCode(String raw) {
    final trimmed = raw.trim();
    if (!trimmed.startsWith(_codePrefix)) return null;
    try {
      final body = trimmed.substring(_codePrefix.length);
      final decoded = jsonDecode(utf8.decode(decodeBase64Url(body)));
      if (decoded is! Map) return null;
      final name = (decoded['n'] as String?)?.trim() ?? '';
      final keyB64 = (decoded['k'] as String?)?.trim() ?? '';
      if (name.isEmpty || keyB64.isEmpty) return null;
      final pub = decodeBase64Url(keyB64);
      if (pub.length != 33 || _decodePoint(pub) == null) return null;
      return ParsedFriendCode(name: name, publicKey: pub);
    } catch (_) {
      return null;
    }
  }
}
