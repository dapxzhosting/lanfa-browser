import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

/// SHA-256 murni Dart (tanpa paket tambahan), bisa dipakai bertahap (streaming).
class Sha256 {
  static const List<int> _k = [
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
  ];

  final Uint32List _h = Uint32List.fromList(
      [0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19]);
  final Uint32List _w = Uint32List(64);
  final Uint8List _buf = Uint8List(64);
  int _bufLen = 0;
  int _total = 0;
  bool _done = false;

  static int _rotr(int x, int n) => ((x >> n) | (x << (32 - n))) & 0xffffffff;

  void _block(Uint8List d, int o) {
    final w = _w;
    for (var i = 0; i < 16; i++) {
      final j = o + i * 4;
      w[i] = (d[j] << 24) | (d[j + 1] << 16) | (d[j + 2] << 8) | d[j + 3];
    }
    for (var i = 16; i < 64; i++) {
      final a = w[i - 15];
      final b = w[i - 2];
      final s0 = _rotr(a, 7) ^ _rotr(a, 18) ^ (a >> 3);
      final s1 = _rotr(b, 17) ^ _rotr(b, 19) ^ (b >> 10);
      w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & 0xffffffff;
    }
    var a = _h[0], b = _h[1], c = _h[2], d0 = _h[3], e = _h[4], f = _h[5], g = _h[6], h = _h[7];
    for (var i = 0; i < 64; i++) {
      final s1 = _rotr(e, 6) ^ _rotr(e, 11) ^ _rotr(e, 25);
      final ch = (e & f) ^ ((~e & 0xffffffff) & g);
      final t1 = (h + s1 + ch + _k[i] + w[i]) & 0xffffffff;
      final s0 = _rotr(a, 2) ^ _rotr(a, 13) ^ _rotr(a, 22);
      final maj = (a & b) ^ (a & c) ^ (b & c);
      final t2 = (s0 + maj) & 0xffffffff;
      h = g;
      g = f;
      f = e;
      e = (d0 + t1) & 0xffffffff;
      d0 = c;
      c = b;
      b = a;
      a = (t1 + t2) & 0xffffffff;
    }
    _h[0] += a;
    _h[1] += b;
    _h[2] += c;
    _h[3] += d0;
    _h[4] += e;
    _h[5] += f;
    _h[6] += g;
    _h[7] += h;
  }

  void add(List<int> data) {
    if (_done) throw StateError('sudah selesai');
    final d = data is Uint8List ? data : Uint8List.fromList(data);
    _total += d.length;
    var i = 0;
    if (_bufLen > 0) {
      while (i < d.length && _bufLen < 64) {
        _buf[_bufLen++] = d[i++];
      }
      if (_bufLen == 64) {
        _block(_buf, 0);
        _bufLen = 0;
      }
    }
    while (i + 64 <= d.length) {
      _block(d, i);
      i += 64;
    }
    while (i < d.length) {
      _buf[_bufLen++] = d[i++];
    }
  }

  String close() {
    if (!_done) {
      _done = true;
      final bits = _total * 8;
      _buf[_bufLen++] = 0x80;
      if (_bufLen > 56) {
        while (_bufLen < 64) {
          _buf[_bufLen++] = 0;
        }
        _block(_buf, 0);
        _bufLen = 0;
      }
      while (_bufLen < 56) {
        _buf[_bufLen++] = 0;
      }
      for (var i = 7; i >= 0; i--) {
        _buf[_bufLen++] = (bits >> (i * 8)) & 0xff;
      }
      _block(_buf, 0);
    }
    final sb = StringBuffer();
    for (final v in _h) {
      sb.write(v.toRadixString(16).padLeft(8, '0'));
    }
    return sb.toString();
  }

  static String ofBytes(List<int> b) => (Sha256()..add(b)).close();
}

/// Hash berkas di isolate terpisah supaya UI tidak tersendat.
Future<String> sha256File(String path) => Isolate.run(() async {
      final h = Sha256();
      await for (final c in File(path).openRead()) {
        h.add(c);
      }
      return h.close();
    });
