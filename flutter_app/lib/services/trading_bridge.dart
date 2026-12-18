import 'dart:async';
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:math';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../models/app_theme.dart';
import '../models/trading_models.dart';

abstract class TradingBackend {
  String get backendLabel;
  EngineSnapshot getSnapshot();
  EngineSnapshot stepTick();
  String? placeOrder({
    required String symbol,
    required String side,
    required String offset,
    required String priceMode,
    double? limitPrice,
    required int volume,
  });
  String? cancelOrder(String orderId);
  String? reversePosition(String symbol, bool isLong);
  void closeAll(String? symbol);
  String? createGrid({
    required String symbol,
    required String name,
    required double lowerPrice,
    required double upperPrice,
    required int gridCount,
    required int lotPerGrid,
    required String mode,
    required String spacing,
    double? stopLossPrice,
    double? takeProfitPrice,
  });
  void toggleGrid(String gridId);
  void deleteGrid(String gridId);
  void dispose();
}

/// Native Rust FFI backend bound to `libquant_core`.
class RustFfiBackend implements TradingBackend {
  final ffi.DynamicLibrary _lib;
  late final ffi.Pointer<ffi.Void> _engine;

  late final ffi.Pointer<ffi.Void> Function(double, int) _create;
  late final void Function(ffi.Pointer<ffi.Void>) _destroy;
  late final void Function(ffi.Pointer<Utf8>) _freeStr;
  late final ffi.Pointer<Utf8> Function(ffi.Pointer<ffi.Void>) _getSnapshot;
  late final ffi.Pointer<Utf8> Function(ffi.Pointer<ffi.Void>) _stepTick;
  late final ffi.Pointer<Utf8> Function(ffi.Pointer<ffi.Void>, ffi.Pointer<Utf8>)
      _placeOrder;
  late final ffi.Pointer<Utf8> Function(ffi.Pointer<ffi.Void>, ffi.Pointer<Utf8>)
      _cancelOrder;
  late final ffi.Pointer<Utf8> Function(
      ffi.Pointer<ffi.Void>, ffi.Pointer<Utf8>, bool) _reversePos;
  late final ffi.Pointer<Utf8> Function(ffi.Pointer<ffi.Void>, ffi.Pointer<Utf8>)
      _closeAll;
  late final ffi.Pointer<Utf8> Function(ffi.Pointer<ffi.Void>, ffi.Pointer<Utf8>)
      _createGrid;
  late final ffi.Pointer<Utf8> Function(ffi.Pointer<ffi.Void>, ffi.Pointer<Utf8>)
      _toggleGrid;
  late final ffi.Pointer<Utf8> Function(ffi.Pointer<ffi.Void>, ffi.Pointer<Utf8>)
      _deleteGrid;

  RustFfiBackend._(this._lib, double initialBalance, int seed) {
    _create = _lib
        .lookup<ffi.NativeFunction<ffi.Pointer<ffi.Void> Function(ffi.Double, ffi.Uint64)>>(
            'engine_create')
        .asFunction();
    _destroy = _lib
        .lookup<ffi.NativeFunction<ffi.Void Function(ffi.Pointer<ffi.Void>)>>(
            'engine_destroy')
        .asFunction();
    _freeStr = _lib
        .lookup<ffi.NativeFunction<ffi.Void Function(ffi.Pointer<Utf8>)>>(
            'engine_free_string')
        .asFunction();
    _getSnapshot = _lib
        .lookup<ffi.NativeFunction<ffi.Pointer<Utf8> Function(ffi.Pointer<ffi.Void>)>>(
            'engine_get_snapshot')
        .asFunction();
    _stepTick = _lib
        .lookup<ffi.NativeFunction<ffi.Pointer<Utf8> Function(ffi.Pointer<ffi.Void>)>>(
            'engine_step_tick')
        .asFunction();
    _placeOrder = _lib
        .lookup<
            ffi.NativeFunction<
                ffi.Pointer<Utf8> Function(
                    ffi.Pointer<ffi.Void>, ffi.Pointer<Utf8>)>>('engine_place_order')
        .asFunction();
    _cancelOrder = _lib
        .lookup<
            ffi.NativeFunction<
                ffi.Pointer<Utf8> Function(
                    ffi.Pointer<ffi.Void>, ffi.Pointer<Utf8>)>>('engine_cancel_order')
        .asFunction();
    _reversePos = _lib
        .lookup<
            ffi.NativeFunction<
                ffi.Pointer<Utf8> Function(ffi.Pointer<ffi.Void>,
                    ffi.Pointer<Utf8>, ffi.Bool)>>('engine_reverse_position')
        .asFunction();
    _closeAll = _lib
        .lookup<
            ffi.NativeFunction<
                ffi.Pointer<Utf8> Function(
                    ffi.Pointer<ffi.Void>, ffi.Pointer<Utf8>)>>('engine_close_all')
        .asFunction();
    _createGrid = _lib
        .lookup<
            ffi.NativeFunction<
                ffi.Pointer<Utf8> Function(
                    ffi.Pointer<ffi.Void>, ffi.Pointer<Utf8>)>>('engine_create_grid')
        .asFunction();
    _toggleGrid = _lib
        .lookup<
            ffi.NativeFunction<
                ffi.Pointer<Utf8> Function(
                    ffi.Pointer<ffi.Void>, ffi.Pointer<Utf8>)>>('engine_toggle_grid')
        .asFunction();
    _deleteGrid = _lib
        .lookup<
            ffi.NativeFunction<
                ffi.Pointer<Utf8> Function(
                    ffi.Pointer<ffi.Void>, ffi.Pointer<Utf8>)>>('engine_delete_grid')
        .asFunction();

    _engine = _create(initialBalance, seed);
  }

  static RustFfiBackend? tryLoad({double initialBalance = 500000.0, int seed = 2026}) {
    try {
      final ffi.DynamicLibrary lib;
      if (Platform.isIOS) {
        lib = ffi.DynamicLibrary.process();
      } else if (Platform.isAndroid) {
        lib = ffi.DynamicLibrary.open('libquant_core.so');
      } else if (Platform.isMacOS) {
        lib = ffi.DynamicLibrary.open('libquant_core.dylib');
      } else if (Platform.isWindows) {
        lib = ffi.DynamicLibrary.open('quant_core.dll');
      } else {
        lib = ffi.DynamicLibrary.open('libquant_core.so');
      }
      return RustFfiBackend._(lib, initialBalance, seed);
    } catch (_) {
      return null;
    }
  }

  @override
  String get backendLabel => 'Rust FFI';

  Map<String, dynamic> _consumeJson(ffi.Pointer<Utf8> ptr) {
    final text = ptr.toDartString();
    _freeStr(ptr);
    return jsonDecode(text) as Map<String, dynamic>;
  }

  @override
  EngineSnapshot getSnapshot() {
    final resp = _consumeJson(_getSnapshot(_engine));
    return EngineSnapshot.fromJson(resp['data'] as Map<String, dynamic>);
  }

  @override
  EngineSnapshot stepTick() {
    final resp = _consumeJson(_stepTick(_engine));
    return EngineSnapshot.fromJson(resp['data'] as Map<String, dynamic>);
  }

  @override
  String? placeOrder({
    required String symbol,
    required String side,
    required String offset,
    required String priceMode,
    double? limitPrice,
    required int volume,
  }) {
    final payload = jsonEncode({
      'symbol': symbol,
      'side': side,
      'offset': offset,
      'price_mode': priceMode,
      'limit_price': limitPrice,
      'volume': volume,
      'source': 'manual',
    }).toNativeUtf8();
    try {
      final resp = _consumeJson(_placeOrder(_engine, payload));
      if (resp['ok'] != true) return resp['error'] as String?;
      final ord = resp['data'] as Map<String, dynamic>;
      if (ord['status'] == 'Rejected') return ord['message'] as String?;
      return null;
    } finally {
      malloc.free(payload);
    }
  }

  @override
  String? cancelOrder(String orderId) {
    final ptr = orderId.toNativeUtf8();
    try {
      final resp = _consumeJson(_cancelOrder(_engine, ptr));
      return resp['ok'] == true ? null : resp['error'] as String?;
    } finally {
      malloc.free(ptr);
    }
  }

  @override
  String? reversePosition(String symbol, bool isLong) {
    final ptr = symbol.toNativeUtf8();
    try {
      final resp = _consumeJson(_reversePos(_engine, ptr, isLong));
      return resp['ok'] == true ? null : resp['error'] as String?;
    } finally {
      malloc.free(ptr);
    }
  }

  @override
  void closeAll(String? symbol) {
    final ptr = (symbol ?? '').toNativeUtf8();
    try {
      _consumeJson(_closeAll(_engine, ptr));
    } finally {
      malloc.free(ptr);
    }
  }

  @override
  String? createGrid({
    required String symbol,
    required String name,
    required double lowerPrice,
    required double upperPrice,
    required int gridCount,
    required int lotPerGrid,
    required String mode,
    required String spacing,
    double? stopLossPrice,
    double? takeProfitPrice,
  }) {
    final payload = jsonEncode({
      'symbol': symbol,
      'name': name,
      'lower_price': lowerPrice,
      'upper_price': upperPrice,
      'grid_count': gridCount,
      'lot_per_grid': lotPerGrid,
      'mode': mode,
      'spacing': spacing,
      'stop_loss_price': stopLossPrice,
      'take_profit_price': takeProfitPrice,
    }).toNativeUtf8();
    try {
      final resp = _consumeJson(_createGrid(_engine, payload));
      return resp['ok'] == true ? null : resp['error'] as String?;
    } finally {
      malloc.free(payload);
    }
  }

  @override
  void toggleGrid(String gridId) {
    final ptr = gridId.toNativeUtf8();
    try {
      _consumeJson(_toggleGrid(_engine, ptr));
    } finally {
      malloc.free(ptr);
    }
  }

  @override
  void deleteGrid(String gridId) {
    final ptr = gridId.toNativeUtf8();
    try {
      _consumeJson(_deleteGrid(_engine, ptr));
    } finally {
      malloc.free(ptr);
    }
  }

  @override
  void dispose() {
    _destroy(_engine);
  }
}

/// Pure-Dart fallback mirroring `rust_core` so `flutter run` works even before compiling Rust.
class LocalDartFallbackBackend implements TradingBackend {
  final Random _rng = Random(2026);
  final List<Instrument> _instruments = [
    const Instrument(
      symbol: 'DCE.p2705',
      name: '棕榈油2705',
      exchange: 'DCE',
      tickSize: 2.0,
      multiplier: 10.0,
      marginRate: 0.10,
      commissionPerLot: 2.5,
    ),
    const Instrument(
      symbol: 'DCE.y2705',
      name: '豆油2705',
      exchange: 'DCE',
      tickSize: 2.0,
      multiplier: 10.0,
      marginRate: 0.10,
      commissionPerLot: 2.5,
    ),
    const Instrument(
      symbol: 'SHFE.ag2703',
      name: '沪银主力2703',
      exchange: 'SHFE',
      tickSize: 1.0,
      multiplier: 15.0,
      marginRate: 0.12,
      commissionPerLot: 6.0,
    ),
    const Instrument(
      symbol: 'CZCE.OI705',
      name: '菜籽油2705',
      exchange: 'CZCE',
      tickSize: 1.0,
      multiplier: 10.0,
      marginRate: 0.10,
      commissionPerLot: 2.0,
    ),
  ];

  final Map<String, QuoteTick> _quotes = {};
  final Map<String, List<KlineBar>> _klines = {};
  final Map<String, PositionRecord> _positions = {};
  final List<OrderRecord> _orders = [];
  final List<GridStrategy> _grids = [];

  double _balance = 500000.0;
  final double _initialBalance = 500000.0;
  double _realizedPnl = 0.0;
  double _commission = 0.0;
  int _tickCount = 0;
  int _orderSeq = 1;
  int _gridSeq = 1;

  LocalDartFallbackBackend() {
    const basePrices = {
      'DCE.p2705': 8948.0,
      'DCE.y2705': 8356.0,
      'SHFE.ag2703': 10954.0,
      'CZCE.OI705': 9778.0,
    };
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final inst in _instruments) {
      final allowNeg = inst.symbol.startsWith('SPC');
      var p = basePrices[inst.symbol]!;
      final bars = <KlineBar>[];
      for (var i = 0; i < 60; i++) {
        final o = p;
        var h = o, l = o;
        for (var j = 0; j < 4; j++) {
          final raw = p + (_rng.nextDouble() - 0.5) * inst.tickSize * 6;
          p = _roundTick(allowNeg ? raw : max(inst.tickSize * 10, raw), inst.tickSize);
          h = max(h, p);
          l = min(l, p);
        }
        bars.add(KlineBar(
          timestampMs: now - (60 - i) * 60000,
          open: o,
          high: h,
          low: l,
          close: p,
          volume: 80 + _rng.nextInt(250),
        ));
      }
      _klines[inst.symbol] = bars;
      _quotes[inst.symbol] = _buildQuote(inst, p, basePrices[inst.symbol]!, bars.first.open, p, p, 12000);
    }
  }

  @override
  String get backendLabel => isLiveQuoteActive ? '实时行情' : '离线模拟';

  bool isLiveQuoteActive = false;
  int _lastKlineSyncMs = 0;

  static String _toSinaCode(String symbol) {
    final s = symbol.trim();
    if (s.startsWith('KQ.m@')) {
      final code = s.split('.').last.replaceAll(RegExp(r'[^a-zA-Z]'), '').toUpperCase();
      return '${code}0';
    }
    final clean = s.contains('.') ? s.split('.').last : s;
    return clean.trim().toUpperCase();
  }

  /// Pulls live preClose & lastPrice for extra symbols (e.g. Night Auction 01/05/09).
  Future<Map<String, (double preClose, double last)>> fetchSinaSummaryForSymbols(
    List<String> symbols,
  ) async {
    final result = <String, (double, double)>{};
    if (symbols.isEmpty) return result;
    final codeToSyms = <String, List<String>>{};
    for (final s in symbols) {
      final code = _toSinaCode(s);
      codeToSyms.putIfAbsent(code, () => []).add(s);
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final listParam = codeToSyms.keys.map((c) => 'nf_$c').join(',');
      final req = await client.getUrl(Uri.parse('https://hq.sinajs.cn/list=$listParam'));
      req.headers.set('Referer', 'https://finance.sina.com.cn');
      req.headers.set('User-Agent', 'Mozilla/5.0');
      final resp = await req.close();
      if (resp.statusCode != 200) return result;
      final bytes = await resp.fold<List<int>>(<int>[], (acc, b) => acc..addAll(b));
      final text = latin1.decode(bytes);
      for (final line in text.split('\n')) {
        final m = RegExp(r'hq_str_nf_([A-Z0-9]+)="([^"]*)"').firstMatch(line);
        if (m == null || m.group(2)!.isEmpty) continue;
        final f = m.group(2)!.split(',');
        if (f.length < 15) continue;
        final closePx = _numOr(f[5], 0);
        final preSettle = _numOr(f[10], 0);
        var last = _numOr(f[8], closePx > 0 ? closePx : preSettle);
        if (last <= 0) last = closePx > 0 ? closePx : preSettle;
        if (closePx <= 0 && preSettle <= 0 && last <= 0) continue;
        // 15:00 日盘收盘后 f[5] 为当日真实收盘价（夜盘竞价基准）；夜盘收盘后/早盘前 f[8] 为昨夜盘收盘价
        final pcFinal = closePx > 0 ? closePx : (last > 0 ? last : preSettle);
        for (final sym in (codeToSyms[m.group(1)!] ?? const <String>[])) {
          result[sym] = (pcFinal, last);
        }
      }
    } catch (_) {
    } finally {
      client.close();
    }
    return result;
  }

  /// Pulls real-time Chinese futures 5-level quotes & 1-min K-lines directly on the phone
  /// (no computer or LAN gateway needed; works over 4G/5G/Wi-Fi anywhere).
  Future<bool> syncLiveQuotesFromPublicApi() async {
    final neededCodes = <String>{};
    final spreadLegs = <String, (String, String)>{};

    for (final inst in _instruments) {
      final spcMatch = RegExp(r'SPC\s*([a-zA-Z0-9]+)&([a-zA-Z0-9]+)', caseSensitive: false)
          .firstMatch(inst.symbol);
      if (spcMatch != null) {
        final leg1 = spcMatch.group(1)!.toUpperCase();
        final leg2 = spcMatch.group(2)!.toUpperCase();
        spreadLegs[inst.symbol] = (leg1, leg2);
        neededCodes.add(leg1);
        neededCodes.add(leg2);
      } else {
        neededCodes.add(_toSinaCode(inst.symbol));
      }
    }
    if (neededCodes.isEmpty) return false;

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      final listParam = neededCodes.map((c) => 'nf_$c').join(',');
      final req = await client.getUrl(Uri.parse('https://hq.sinajs.cn/list=$listParam'));
      req.headers.set('Referer', 'https://finance.sina.com.cn');
      req.headers.set('User-Agent', 'Mozilla/5.0');
      final resp = await req.close();
      if (resp.statusCode != 200) return false;
      final bytes = await resp.fold<List<int>>(<int>[], (acc, b) => acc..addAll(b));
      // Use latin1 so GBK Chinese bytes never cause UTF-8 FormatException; numbers are pure ASCII
      final text = latin1.decode(bytes);

      final parsed = <String, List<String>>{};
      for (final line in text.split('\n')) {
        final m = RegExp(r'hq_str_nf_([A-Z0-9]+)="([^"]*)"').firstMatch(line);
        if (m != null && m.group(2)!.isNotEmpty) {
          parsed[m.group(1)!] = m.group(2)!.split(',');
        }
      }
      if (parsed.isEmpty) return false;

      final nowMs = DateTime.now().millisecondsSinceEpoch;
      for (final inst in _instruments) {
        if (spreadLegs.containsKey(inst.symbol)) {
          final (c1, c2) = spreadLegs[inst.symbol]!;
          final f1 = parsed[c1];
          final f2 = parsed[c2];
          if (f1 == null || f2 == null || f1.length < 15 || f2.length < 15) continue;
          final l1 = _numOr(f1[8], _numOr(f1[10], 0));
          final l2 = _numOr(f2[8], _numOr(f2[10], 0));
          final pre1 = _numOr(f1[10], l1);
          final pre2 = _numOr(f2[10], l2);
          final b1 = _numOr(f1[6], l1);
          final a1 = _numOr(f1[7], l1);
          final b2 = _numOr(f2[6], l2);
          final a2 = _numOr(f2[7], l2);

          final last = _roundTick(l1 - l2, inst.tickSize);
          final pre = _roundTick(pre1 - pre2, inst.tickSize);
          final bid1 = _roundTick(b1 - a2, inst.tickSize);
          final ask1 = _roundTick(a1 - b2, inst.tickSize);
          final asks = List.generate(
            5,
            (i) => PriceLevel(price: _roundTick(ask1 + i * inst.tickSize, inst.tickSize), volume: 10 + i * 3),
          );
          final bids = List.generate(
            5,
            (i) => PriceLevel(price: _roundTick(bid1 - i * inst.tickSize, inst.tickSize), volume: 10 + i * 3),
          );
          final prevQ = _quotes[inst.symbol];
          final chg = last - pre;
          _quotes[inst.symbol] = QuoteTick(
            symbol: inst.symbol,
            lastPrice: last,
            preClose: pre,
            open: prevQ?.open ?? last,
            high: prevQ != null ? max(prevQ.high, last) : last,
            low: prevQ != null ? min(prevQ.low, last) : last,
            volume: (_numOr(f1[14], 0) + _numOr(f2[14], 0)).round(),
            change: chg,
            changePct: pre.abs() > 0 ? (chg / pre.abs()) * 100 : 0,
            asks: asks,
            bids: bids,
            timestampMs: nowMs,
          );
          _appendLiveTickToKlines(inst.symbol, last, nowMs);
        } else {
          final code = _toSinaCode(inst.symbol);
          final f = parsed[code];
          if (f == null || f.length < 15) continue;
          final pre = _numOr(f[10], 0);
          var last = _numOr(f[8], pre);
          if (last <= 0 && pre > 0) last = pre;
          if (last <= 0) continue;
          final open = _numOr(f[2], last);
          final high = _numOr(f[3], last);
          final low = _numOr(f[4], last);
          final bid1 = _numOr(f[6], last);
          final ask1 = _numOr(f[7], last);
          final bid1Vol = _numOr(f[11], 10).round();
          final ask1Vol = _numOr(f[12], 10).round();
          final vol = _numOr(f[14], 0).round();

          final bids = <PriceLevel>[PriceLevel(price: bid1 > 0 ? bid1 : last, volume: bid1Vol)];
          final asks = <PriceLevel>[PriceLevel(price: ask1 > 0 ? ask1 : last, volume: ask1Vol)];
          // Levels 2..5 at indices 28..35 (bids) and 36..43 (asks) when present
          for (var lv = 0; lv < 4; lv++) {
            final bp = f.length > 29 + lv * 2 ? _numOr(f[28 + lv * 2], 0) : 0.0;
            final bv = f.length > 29 + lv * 2 ? _numOr(f[29 + lv * 2], 0).round() : 0;
            bids.add(PriceLevel(
              price: bp > 0 ? bp : _roundTick((bid1 > 0 ? bid1 : last) - (lv + 1) * inst.tickSize, inst.tickSize),
              volume: bv > 0 ? bv : max(1, bid1Vol ~/ 2),
            ));
            final ap = f.length > 37 + lv * 2 ? _numOr(f[36 + lv * 2], 0) : 0.0;
            final av = f.length > 37 + lv * 2 ? _numOr(f[37 + lv * 2], 0).round() : 0;
            asks.add(PriceLevel(
              price: ap > 0 ? ap : _roundTick((ask1 > 0 ? ask1 : last) + (lv + 1) * inst.tickSize, inst.tickSize),
              volume: av > 0 ? av : max(1, ask1Vol ~/ 2),
            ));
          }

          final chg = pre > 0 ? last - pre : 0.0;
          _quotes[inst.symbol] = QuoteTick(
            symbol: inst.symbol,
            lastPrice: last,
            preClose: pre > 0 ? pre : last,
            open: open > 0 ? open : last,
            high: high > 0 ? high : last,
            low: low > 0 ? low : last,
            volume: vol,
            change: chg,
            changePct: pre > 0 ? (chg / pre) * 100 : 0,
            asks: asks,
            bids: bids,
            timestampMs: nowMs,
          );
          _appendLiveTickToKlines(inst.symbol, last, nowMs);
        }
      }

      // Periodically sync real 5-min K-line history (every 20s or first connect)
      if (!isLiveQuoteActive || nowMs - _lastKlineSyncMs > 20000) {
        _lastKlineSyncMs = nowMs;
        await _syncRealKlines(client, spreadLegs);
      }

      isLiveQuoteActive = true;
      _recalcPositions();
      return true;
    } catch (_) {
      return false;
    } finally {
      client.close();
    }
  }

  Future<void> _syncRealKlines(
    HttpClient client,
    Map<String, (String, String)> spreadLegs,
  ) async {
    Future<List<KlineBar>> fetchBars(String sinaCode) async {
      try {
        final u = Uri.parse(
          'https://stock2.finance.sina.com.cn/futures/api/jsonp.php/var%20_k=/InnerFuturesNewService.getFewMinLine?symbol=$sinaCode&type=5',
        );
        final req = await client.getUrl(u);
        req.headers.set('Referer', 'https://finance.sina.com.cn');
        req.headers.set('User-Agent', 'Mozilla/5.0');
        final resp = await req.close();
        if (resp.statusCode != 200) return const [];
        final body = await resp.transform(utf8.decoder).join();
        final start = body.indexOf('[');
        final end = body.lastIndexOf(']');
        if (start < 0 || end <= start) return const [];
        final arr = jsonDecode(body.substring(start, end + 1)) as List;
        final out = <KlineBar>[];
        for (final item in arr.skip(max(0, arr.length - 60))) {
          final m = item as Map<String, dynamic>;
          final c = double.tryParse('${m['c']}') ?? 0;
          if (c == 0) continue;
          out.add(KlineBar(
            timestampMs: DateTime.tryParse('${m['d']}')?.millisecondsSinceEpoch ?? 0,
            open: double.tryParse('${m['o']}') ?? c,
            high: double.tryParse('${m['h']}') ?? c,
            low: double.tryParse('${m['l']}') ?? c,
            close: c,
            volume: int.tryParse('${m['v']}') ?? 0,
          ));
        }
        return out;
      } catch (_) {
        return const [];
      }
    }

    for (final inst in _instruments) {
      if (spreadLegs.containsKey(inst.symbol)) {
        final (c1, c2) = spreadLegs[inst.symbol]!;
        final b1 = await fetchBars(c1);
        final b2 = await fetchBars(c2);
        final n = min(b1.length, b2.length);
        if (n >= 5) {
          final spBars = <KlineBar>[];
          for (var i = 0; i < n; i++) {
            final x1 = b1[b1.length - n + i];
            final x2 = b2[b2.length - n + i];
            final o = _roundTick(x1.open - x2.open, inst.tickSize);
            final c = _roundTick(x1.close - x2.close, inst.tickSize);
            spBars.add(KlineBar(
              timestampMs: x1.timestampMs,
              open: o,
              high: max(o, c) + inst.tickSize,
              low: min(o, c) - inst.tickSize,
              close: c,
              volume: x1.volume + x2.volume,
            ));
          }
          _klines[inst.symbol] = spBars;
        }
      } else {
        final bars = await fetchBars(_toSinaCode(inst.symbol));
        if (bars.length >= 5) {
          _klines[inst.symbol] = bars;
        }
      }
    }
  }

  void _appendLiveTickToKlines(String symbol, double price, int nowMs) {
    final bars = _klines[symbol];
    if (bars == null || bars.isEmpty) return;
    final last = bars.last;
    if (nowMs - last.timestampMs > 300000 && last.timestampMs > 0) {
      bars.add(KlineBar(
        timestampMs: nowMs,
        open: price,
        high: price,
        low: price,
        close: price,
        volume: 1,
      ));
      if (bars.length > 120) bars.removeAt(0);
    } else {
      bars[bars.length - 1] = KlineBar(
        timestampMs: last.timestampMs,
        open: last.open,
        high: max(last.high, price),
        low: min(last.low, price),
        close: price,
        volume: last.volume,
      );
    }
  }

  double _numOr(String raw, double fallback) {
    final v = double.tryParse(raw.trim());
    return (v == null || v.isNaN || v.isInfinite) ? fallback : v;
  }

  double _roundTick(double price, double tick) =>
      ((price / tick).round() * tick * 1e6).round() / 1e6;

  QuoteTick _buildQuote(Instrument inst, double last, double preClose, double open, double high, double low, int vol) {
    final asks = List.generate(
      5,
      (i) => PriceLevel(price: _roundTick(last + (i + 1) * inst.tickSize, inst.tickSize), volume: 20 + _rng.nextInt(150)),
    );
    final bids = List.generate(
      5,
      (i) => PriceLevel(price: _roundTick(max(inst.tickSize, last - i * inst.tickSize), inst.tickSize), volume: 20 + _rng.nextInt(150)),
    );
    final chg = last - preClose;
    return QuoteTick(
      symbol: inst.symbol,
      lastPrice: last,
      preClose: preClose,
      open: open,
      high: max(high, last),
      low: min(low, last),
      volume: vol,
      change: chg,
      changePct: preClose > 0 ? (chg / preClose) * 100 : 0,
      asks: asks,
      bids: bids,
      timestampMs: DateTime.now().millisecondsSinceEpoch,
    );
  }

  @override
  EngineSnapshot stepTick() {
    _tickCount++;
    for (final inst in _instruments) {
      final allowNeg = inst.symbol.startsWith('SPC');
      final prev = _quotes[inst.symbol]!;
      final drift = (prev.preClose - prev.lastPrice) * 0.015;
      final shock = (_rng.nextDouble() - 0.5) * inst.tickSize * 4.5;
      final rawNext = prev.lastPrice + drift + shock;
      final nextP = _roundTick(allowNeg ? rawNext : max(inst.tickSize * 10, rawNext), inst.tickSize);
      final q = _buildQuote(inst, nextP, prev.preClose, prev.open, prev.high, prev.low, prev.volume + 30 + _rng.nextInt(120));
      _quotes[inst.symbol] = q;

      final bars = _klines[inst.symbol]!;
      if (_tickCount % 8 == 0) {
        bars.add(KlineBar(timestampMs: q.timestampMs, open: prev.lastPrice, high: max(prev.lastPrice, nextP), low: min(prev.lastPrice, nextP), close: nextP, volume: 60));
        if (bars.length > 120) bars.removeAt(0);
      } else {
        final b = bars.last;
        bars[bars.length - 1] = KlineBar(
          timestampMs: b.timestampMs,
          open: b.open,
          high: max(b.high, nextP),
          low: min(b.low, nextP),
          close: nextP,
          volume: b.volume + 30,
        );
      }

      _evaluateGridsForSymbol(inst, nextP);
    }
    _recalcPositions();
    return getSnapshot();
  }

  void _evaluateGridsForSymbol(Instrument inst, double lastPrice) {
    for (var gi = 0; gi < _grids.length; gi++) {
      final g = _grids[gi];
      if (!g.active || g.symbol != inst.symbol) continue;

      final levels = List<GridLevelState>.from(g.levels);
      var trades = g.completedTrades;
      var profit = g.realizedProfit;
      var note = g.lastTriggerNote;

      for (var i = 0; i < levels.length; i++) {
        final lv = levels[i];
        if (lv.direction == 'Long') {
          if (!lv.hasPosition && i + 1 < levels.length && lastPrice <= lv.price) {
            levels[i] = GridLevelState(index: lv.index, price: lv.price, hasPosition: true, direction: 'Long', entryPrice: lastPrice);
            note = '格#${i + 1} 触发买开 @ ${lastPrice.toStringAsFixed(2)}';
            placeOrder(symbol: g.symbol, side: 'Buy', offset: 'Open', priceMode: 'Counterparty', volume: g.lotPerGrid);
          } else if (lv.hasPosition && i + 1 < levels.length && lastPrice >= levels[i + 1].price) {
            final pnl = (lastPrice - lv.entryPrice) * inst.multiplier * g.lotPerGrid - inst.commissionPerLot * 2 * g.lotPerGrid;
            levels[i] = GridLevelState(index: lv.index, price: lv.price, hasPosition: false, direction: 'Long', entryPrice: 0);
            trades++;
            profit += pnl;
            note = '格#${i + 1} 触发卖平 @ ${lastPrice.toStringAsFixed(2)} (${pnl >= 0 ? '+' : ''}${pnl.toStringAsFixed(1)})';
            placeOrder(symbol: g.symbol, side: 'Sell', offset: 'Close', priceMode: 'Counterparty', volume: g.lotPerGrid);
          }
        } else {
          if (!lv.hasPosition && i > 0 && lastPrice >= lv.price) {
            levels[i] = GridLevelState(index: lv.index, price: lv.price, hasPosition: true, direction: 'Short', entryPrice: lastPrice);
            note = '格#${i + 1} 触发卖开 @ ${lastPrice.toStringAsFixed(2)}';
            placeOrder(symbol: g.symbol, side: 'Sell', offset: 'Open', priceMode: 'Counterparty', volume: g.lotPerGrid);
          } else if (lv.hasPosition && i > 0 && lastPrice <= levels[i - 1].price) {
            final pnl = (lv.entryPrice - lastPrice) * inst.multiplier * g.lotPerGrid - inst.commissionPerLot * 2 * g.lotPerGrid;
            levels[i] = GridLevelState(index: lv.index, price: lv.price, hasPosition: false, direction: 'Short', entryPrice: 0);
            trades++;
            profit += pnl;
            note = '格#${i + 1} 触发买平 @ ${lastPrice.toStringAsFixed(2)} (${pnl >= 0 ? '+' : ''}${pnl.toStringAsFixed(1)})';
            placeOrder(symbol: g.symbol, side: 'Buy', offset: 'Close', priceMode: 'Counterparty', volume: g.lotPerGrid);
          }
        }
      }

      _grids[gi] = GridStrategy(
        id: g.id,
        symbol: g.symbol,
        name: g.name,
        lowerPrice: g.lowerPrice,
        upperPrice: g.upperPrice,
        basePrice: g.basePrice,
        gridCount: g.gridCount,
        lotPerGrid: g.lotPerGrid,
        mode: g.mode,
        spacing: g.spacing,
        active: g.active,
        stopLossPrice: g.stopLossPrice,
        takeProfitPrice: g.takeProfitPrice,
        levels: levels,
        completedTrades: trades,
        realizedProfit: profit,
        lastTriggerNote: note,
      );
    }
  }

  @override
  String? placeOrder({
    required String symbol,
    required String side,
    required String offset,
    required String priceMode,
    double? limitPrice,
    required int volume,
  }) {
    if (volume <= 0) return '下单手数必须大于 0';
    final inst = _instruments.firstWhere((e) => e.symbol == symbol);
    final q = _quotes[symbol]!;
    final fillPrice = priceMode == 'Limit' && limitPrice != null
        ? _roundTick(limitPrice, inst.tickSize)
        : (side == 'Buy' ? q.asks.first.price : q.bids.first.price);

    final id = 'ORD${(_orderSeq++).toString().padLeft(6, '0')}';

    if (offset == 'Close') {
      final dir = side == 'Sell' ? 'Long' : 'Short';
      final key = '$symbol|$dir';
      final pos = _positions[key];
      if (pos == null || pos.volume < volume) {
        _orders.insert(0, OrderRecord(id: id, symbol: symbol, side: side, offset: offset, priceMode: priceMode, price: fillPrice, volume: volume, filledVolume: 0, filledPrice: 0, status: 'Rejected', source: 'manual', message: '可平持仓不足'));
        return '可平持仓不足';
      }
      final pnl = (dir == 'Long' ? (fillPrice - pos.avgPrice) : (pos.avgPrice - fillPrice)) * inst.multiplier * volume;
      final fee = inst.commissionPerLot * volume;
      _realizedPnl += pnl;
      _commission += fee;
      _balance += pnl - fee;
      final remain = pos.volume - volume;
      if (remain <= 0) {
        _positions.remove(key);
      } else {
        _positions[key] = PositionRecord(symbol: symbol, direction: dir, volume: remain, avgPrice: pos.avgPrice, lastPrice: q.lastPrice, unrealizedPnl: pos.unrealizedPnl, marginUsed: pos.marginUsed);
      }
    } else {
      final dir = side == 'Buy' ? 'Long' : 'Short';
      final key = '$symbol|$dir';
      final existing = _positions[key];
      final fee = inst.commissionPerLot * volume;
      _commission += fee;
      _balance -= fee;
      if (existing == null) {
        _positions[key] = PositionRecord(symbol: symbol, direction: dir, volume: volume, avgPrice: fillPrice, lastPrice: q.lastPrice, unrealizedPnl: 0, marginUsed: fillPrice * inst.multiplier * volume * inst.marginRate);
      } else {
        final newVol = existing.volume + volume;
        final newAvg = (existing.avgPrice * existing.volume + fillPrice * volume) / newVol;
        _positions[key] = PositionRecord(symbol: symbol, direction: dir, volume: newVol, avgPrice: newAvg, lastPrice: q.lastPrice, unrealizedPnl: 0, marginUsed: fillPrice * inst.multiplier * newVol * inst.marginRate);
      }
    }

    _orders.insert(0, OrderRecord(id: id, symbol: symbol, side: side, offset: offset, priceMode: priceMode, price: fillPrice, volume: volume, filledVolume: volume, filledPrice: fillPrice, status: 'Filled', source: 'manual', message: '全部成交 @ ${fillPrice.toStringAsFixed(2)}'));
    if (_orders.length > 200) _orders.removeLast();
    _recalcPositions();
    return null;
  }

  void _recalcPositions() {
    for (final key in _positions.keys.toList()) {
      final p = _positions[key]!;
      final inst = _instruments.firstWhere((e) => e.symbol == p.symbol);
      final q = _quotes[p.symbol]!;
      final uPnl = (p.direction == 'Long' ? (q.lastPrice - p.avgPrice) : (p.avgPrice - q.lastPrice)) * inst.multiplier * p.volume;
      final margin = q.lastPrice * inst.multiplier * p.volume * inst.marginRate;
      _positions[key] = PositionRecord(symbol: p.symbol, direction: p.direction, volume: p.volume, avgPrice: p.avgPrice, lastPrice: q.lastPrice, unrealizedPnl: uPnl, marginUsed: margin);
    }
  }

  @override
  String? cancelOrder(String orderId) => null;

  @override
  String? reversePosition(String symbol, bool isLong) {
    final key = '$symbol|${isLong ? 'Long' : 'Short'}';
    final pos = _positions[key];
    if (pos == null) return '无对应持仓可反手';
    final closeSide = isLong ? 'Sell' : 'Buy';
    placeOrder(symbol: symbol, side: closeSide, offset: 'Close', priceMode: 'Counterparty', volume: pos.volume);
    placeOrder(symbol: symbol, side: closeSide, offset: 'Open', priceMode: 'Counterparty', volume: pos.volume);
    return null;
  }

  @override
  void closeAll(String? symbol) {
    for (final p in _positions.values.toList()) {
      if (symbol != null && p.symbol != symbol) continue;
      placeOrder(symbol: p.symbol, side: p.direction == 'Long' ? 'Sell' : 'Buy', offset: 'Close', priceMode: 'Counterparty', volume: p.volume);
    }
  }

  @override
  String? createGrid({
    required String symbol,
    required String name,
    required double lowerPrice,
    required double upperPrice,
    required int gridCount,
    required int lotPerGrid,
    required String mode,
    required String spacing,
    double? stopLossPrice,
    double? takeProfitPrice,
  }) {
    if (upperPrice <= lowerPrice || gridCount < 2) return '网格参数无效';
    final inst = _instruments.firstWhere((e) => e.symbol == symbol);
    final base = _quotes[symbol]!.lastPrice;
    final levels = List.generate(gridCount + 1, (i) {
      final ratio = i / gridCount;
      final raw = spacing == 'Arithmetic'
          ? lowerPrice + (upperPrice - lowerPrice) * ratio
          : lowerPrice * pow(upperPrice / lowerPrice, ratio);
      final p = _roundTick(raw.toDouble(), inst.tickSize);
      final dir = mode == 'LongOnly'
          ? 'Long'
          : mode == 'ShortOnly'
              ? 'Short'
              : (p <= base ? 'Long' : 'Short');
      return GridLevelState(index: i, price: p, hasPosition: false, direction: dir, entryPrice: 0);
    });
    _grids.add(GridStrategy(
      id: 'GRID${(_gridSeq++).toString().padLeft(3, '0')}',
      symbol: symbol,
      name: name.isEmpty ? '$symbol 网格' : name,
      lowerPrice: lowerPrice,
      upperPrice: upperPrice,
      basePrice: base,
      gridCount: gridCount,
      lotPerGrid: lotPerGrid,
      mode: mode,
      spacing: spacing,
      active: true,
      stopLossPrice: stopLossPrice,
      takeProfitPrice: takeProfitPrice,
      levels: levels,
      completedTrades: 0,
      realizedProfit: 0,
      lastTriggerNote: '已启动，基准价 ${base.toStringAsFixed(2)}',
    ));
    return null;
  }

  @override
  void toggleGrid(String gridId) {
    final idx = _grids.indexWhere((g) => g.id == gridId);
    if (idx < 0) return;
    final g = _grids[idx];
    _grids[idx] = GridStrategy(
      id: g.id,
      symbol: g.symbol,
      name: g.name,
      lowerPrice: g.lowerPrice,
      upperPrice: g.upperPrice,
      basePrice: g.basePrice,
      gridCount: g.gridCount,
      lotPerGrid: g.lotPerGrid,
      mode: g.mode,
      spacing: g.spacing,
      active: !g.active,
      stopLossPrice: g.stopLossPrice,
      takeProfitPrice: g.takeProfitPrice,
      levels: g.levels,
      completedTrades: g.completedTrades,
      realizedProfit: g.realizedProfit,
      lastTriggerNote: !g.active ? '手动恢复运行' : '手动暂停',
    );
  }

  @override
  void deleteGrid(String gridId) {
    _grids.removeWhere((g) => g.id == gridId);
  }

  @override
  EngineSnapshot getSnapshot() {
    final uPnl = _positions.values.fold<double>(0, (s, p) => s + p.unrealizedPnl);
    final margin = _positions.values.fold<double>(0, (s, p) => s + p.marginUsed);
    final equity = _balance + uPnl;
    return EngineSnapshot(
      instruments: _instruments,
      quotes: _instruments.map((i) => _quotes[i.symbol]!).toList(),
      klines: Map<String, List<KlineBar>>.from(_klines),
      account: AccountSummary(
        initialBalance: _initialBalance,
        balance: _balance,
        equity: equity,
        available: max(0, equity - margin),
        marginUsed: margin,
        unrealizedPnl: uPnl,
        realizedPnl: _realizedPnl,
        commission: _commission,
      ),
      positions: _positions.values.toList(),
      orders: List<OrderRecord>.from(_orders),
      grids: List<GridStrategy>.from(_grids),
    );
  }

  @override
  void dispose() {}

  void addInstrument(Instrument inst, double basePrice) {
    if (_instruments.any((e) => e.symbol == inst.symbol)) return;
    _instruments.add(inst);
    final allowNeg = inst.symbol.startsWith('SPC');
    final now = DateTime.now().millisecondsSinceEpoch;
    var p = basePrice;
    final bars = <KlineBar>[];
    for (var i = 0; i < 60; i++) {
      final o = p;
      var h = o, l = o;
      for (var j = 0; j < 4; j++) {
        final raw = p + (_rng.nextDouble() - 0.5) * inst.tickSize * 6;
        p = _roundTick(allowNeg ? raw : max(inst.tickSize * 10, raw), inst.tickSize);
        h = max(h, p);
        l = min(l, p);
      }
      bars.add(KlineBar(
        timestampMs: now - (60 - i) * 60000,
        open: o,
        high: h,
        low: l,
        close: p,
        volume: 80 + _rng.nextInt(250),
      ));
    }
    _klines[inst.symbol] = bars;
    _quotes[inst.symbol] = _buildQuote(inst, p, basePrice, bars.first.open, p, p, 12000);
  }

  bool removeInstrument(String symbol) {
    if (_instruments.length <= 1) return false;
    _instruments.removeWhere((e) => e.symbol == symbol);
    _quotes.remove(symbol);
    _klines.remove(symbol);
    return true;
  }
}

class TradingController extends ChangeNotifier {
  late final TradingBackend _localBackend;
  late EngineSnapshot snapshot;
  String selectedSymbol = 'DCE.p2705';
  double? selectedLimitPrice;
  bool isRunning = true;
  Timer? _timer;

  // Cloud trading switch state (行情自动直连；点亮=云端交易，点灭=手机本地交易)
  WebSocketChannel? _wsChannel;
  StreamSubscription? _wsSub;
  bool _hasReceivedTqSnapshot = false;
  bool _isHttpHubConnected = false;
  Timer? _httpHubTimer;
  bool _pollingHub = false;
  final Map<String, int> _hubSymbolPort = {}; // symbol -> cloud strategy port
  List<AdvancedGridStrategy> cloudStrategies = [];
  NightAuctionState? cloudNightAuction;
  bool _hasLocalAuctionConfig = false;
  bool _pushedLocalAuctionOnce = false;
  late NightAuctionState localNightAuction;
  AccountSummary? _cloudAccount;
  List<PositionRecord> _cloudPositions = [];
  List<OrderRecord> _cloudOrders = [];
  List<OrderRecord> _cloudTrades = [];
  List<Instrument>? _cloudInstruments;
  List<QuoteTick>? _cloudQuotes;
  Map<String, List<KlineBar>>? _cloudKlines;
  String? _cloudAccountMode;
  String? _cloudBrokerLabel;
  bool _cloudHasLiveConfig = false;
  bool _cloudHasKqConfig = false;
  bool _switchingAccount = false;
  final Map<String, DateTime> _advGridLocalLockUntil = {};
  final Map<String, DateTime> _advGridDeletedUntil = {};
  final Map<String, Timer> _advGridParamTimers = {};
  int _hubConsecutiveFailures = 0;
  bool _appInBackground = false;
  int _cloudStateRev = 0;
  int _hubCmdInFlight = 0;

  static const String defaultCloudGatewayUrl = 'http://106.15.124.217:8766';

  bool cloudDesired = false;
  String? tqGatewayUrl = defaultCloudGatewayUrl;
  bool _hasUserSavedCloudConfig = false;
  String? savedCloudUser;
  String? savedCloudPass;
  String? tqStatusMessage;
  AppBgPreset bgPreset = AppBgPreset.midnightGray;
  AppPalette get palette => AppPalette.of(bgPreset);

  bool get isTqConnected =>
      (_wsChannel != null && _hasReceivedTqSnapshot) || _isHttpHubConnected;

  String get currentAccountMode =>
      _cloudAccountMode ?? snapshot.accountMode ?? 'sim';

  bool get isLiveAccount => isTqConnected && currentAccountMode == 'live';

  bool get hasLiveConfig => _cloudHasLiveConfig || snapshot.hasLiveConfig;

  bool get hasKqConfig => _cloudHasKqConfig || snapshot.hasKqConfig;

  bool get isSwitchingAccount => _switchingAccount;

  String get currentBrokerLabel =>
      _cloudBrokerLabel ??
      snapshot.brokerLabel ??
      (isTqConnected ? (isLiveAccount ? '实盘账户' : '模拟账户') : '本地模拟');

  NightAuctionState get nightAuction =>
      (isTqConnected && cloudNightAuction != null)
          ? cloudNightAuction!
          : localNightAuction;

  String get quoteStatusLabel {
    if (isTqConnected) {
      if (_cloudAccountMode == 'live' || snapshot.accountMode == 'live') {
        return '实盘·已上云';
      }
      if (_cloudAccountMode == 'sim' || _cloudAccountMode == 'kq' ||
          snapshot.accountMode == 'sim' || snapshot.accountMode == 'kq') {
        return '模拟·已上云';
      }
      return '实时·已上云';
    }
    if (cloudDesired) return '连接云端中...';
    if (_localBackend is LocalDartFallbackBackend &&
        (_localBackend as LocalDartFallbackBackend).isLiveQuoteActive) {
      return '实时·本地';
    }
    return _localBackend.backendLabel;
  }

  // Advanced dynamic chain grid strategies (LongP2705_pure.py parameter model)
  final List<AdvancedGridStrategy> advancedGrids = [];
  int _advGridSeq = 1;
  int _advEntrySeq = 1;

  List<AdvancedGridStrategy> get currentSymbolAdvancedGrids {
    if ((isTqConnected || cloudDesired) && cloudStrategies.isNotEmpty) {
      final matched = cloudStrategies.where((g) => g.symbol == selectedSymbol).toList();
      if (matched.isNotEmpty || cloudStrategies.any((g) => g.id.startsWith('STR_'))) {
        return matched;
      }
      return cloudStrategies;
    }
    return advancedGrids.where((g) => g.symbol == selectedSymbol).toList();
  }

  int get activeStrategyCount => (isTqConnected || (cloudDesired && cloudStrategies.isNotEmpty))
      ? (cloudStrategies.where((g) => g.active).length + (nightAuction.running ? 1 : 0))
      : (snapshot.grids.where((g) => g.active).length +
          advancedGrids.where((g) => g.active).length +
          (nightAuction.running ? 1 : 0));

  TradingController() {
    _localBackend = RustFfiBackend.tryLoad() ?? LocalDartFallbackBackend();
    snapshot = _localBackend.getSnapshot();
    _seedDefaultStrategies();
    _seedDefaultNightAuction();
    _loadHotStrategiesCache();
    _loadSavedNightAuctionConfig();
    _loadSavedCloudConfig();
    _loadSavedTheme();
    _startTimer();
  }

  String strategyVersion = '2026.12.06.2';
  static const String _cnStrategyUrl = 'http://111.229.101.39/quant-mobile/release/strategies.json';
  static const String _lanStrategyUrl = 'http://10.0.0.40:8790/release/strategies.json';
  static const String _rawStrategyUrl =
      'https://raw.githubusercontent.com/elliepere-tech/quant-mobile-trader/main/preview_web/release/strategies.json';

  Future<void> _loadHotStrategiesCache() async {
    try {
      final dir = await getApplicationSupportDirectory();
      final f = File('${dir.path}/hot_strategies.json');
      if (await f.exists()) {
        _applyHotStrategyPayload(await f.readAsString());
        notifyListeners();
      }
    } catch (_) {}
  }

  int _applyHotStrategyPayload(String rawJson) {
    final decoded = jsonDecode(rawJson) as Map<String, dynamic>;
    final ver = decoded['strategy_version']?.toString();
    if (ver != null && ver.isNotEmpty) {
      strategyVersion = ver;
    }
    final list = (decoded['strategies'] as List? ?? const []);
    var count = 0;
    for (final item in list) {
      if (item is! Map) continue;
      final m = Map<String, dynamic>.from(item);
      final id = m['id']?.toString() ?? '';
      if (id.isEmpty) continue;
      final idx = advancedGrids.indexWhere((g) => g.id == id);
      final sym = m['symbol']?.toString() ?? 'DCE.p2705';
      final name = m['name']?.toString() ?? id;
      final dir = m['direction']?.toString() == 'Short' ? 'Short' : 'Long';
      final plan = (m['planLots'] as num?)?.toInt() ?? 100;
      final lot = (m['lotsPerOrder'] as num?)?.toInt() ?? 1;
      final step = (m['gridStepPoints'] as num?)?.toInt() ?? 2;
      final sGap = (m['sellGap'] as num?)?.toInt() ?? 7;
      final bGap = (m['buyGap'] as num?)?.toInt() ?? 5;
      final gearOn = m['gearEnable'] as bool? ?? true;
      final widenOn = m['stepWidenEnable'] as bool? ?? true;
      final rollOn = m['rollEnable'] as bool? ?? true;
      final rollPct = (m['rollPoolPct'] as num?)?.toInt() ?? 100;
      final rearrOn = m['rearrangeEnable'] as bool? ?? true;
      final rearrFullOn = m['rearrangeFullEnable'] as bool? ?? false;
      final noFillSec = (m['noFillRearrangeSec'] as num?)?.toInt() ?? 60;
      final autoSessOn = m['autoSessionEnable'] as bool? ?? true;
      final keepActiveOn = m['keepActiveAfterClose'] as bool? ?? false;

      if (idx >= 0) {
        final cur = advancedGrids[idx];
        final (effSGap, effBGap) = _resolveGear(cur.copyWith(planLots: plan, gearEnable: gearOn, sellGap: sGap, buyGap: bGap), cur.heldLots);
        final effStep = _resolveStepTicks(cur.copyWith(planLots: plan, stepWidenEnable: widenOn, gridStepPoints: step), cur.heldLots);
        advancedGrids[idx] = cur.copyWith(
          symbol: sym,
          name: name,
          direction: dir,
          planLots: plan,
          lotsPerOrder: lot,
          gridStepPoints: step,
          sellGap: sGap,
          buyGap: bGap,
          gearEnable: gearOn,
          stepWidenEnable: widenOn,
          rollEnable: rollOn,
          rollPoolPct: rollPct,
          rearrangeEnable: rearrOn,
          rearrangeFullEnable: rearrFullOn,
          noFillRearrangeSec: noFillSec,
          autoSessionEnable: autoSessOn,
          keepActiveAfterClose: keepActiveOn,
          activeSellGap: effSGap,
          activeBuyGap: effBGap,
          effectiveStepTicks: effStep,
          lastEvent: '已热更新至 v$strategyVersion',
        );
      } else {
        final qMatch = snapshot.quotes.where((q) => q.symbol == sym);
        final px = qMatch.isNotEmpty ? qMatch.first.lastPrice : 3420.0;
        advancedGrids.add(AdvancedGridStrategy(
          id: id,
          symbol: sym,
          name: name,
          direction: dir,
          planLots: plan,
          lotsPerOrder: lot,
          gridStepPoints: step,
          sellGap: sGap,
          buyGap: bGap,
          gearEnable: gearOn,
          stepWidenEnable: widenOn,
          rollEnable: rollOn,
          rollPoolPct: rollPct,
          rearrangeEnable: rearrOn,
          rearrangeFullEnable: rearrFullOn,
          noFillRearrangeSec: noFillSec,
          autoSessionEnable: autoSessOn,
          keepActiveAfterClose: keepActiveOn,
          pxFloor: null,
          pxCeil: null,
          active: false,
          nextOpenPrice: dir == 'Long' ? px - step : px + step,
          activeSellGap: dir == 'Long' ? 7 : 6,
          activeBuyGap: dir == 'Long' ? 6 : 7,
          effectiveStepTicks: step,
          entries: const [],
          pairCount: 0,
          realizedPoints: 0.0,
          lastEvent: '热更新新增 v$strategyVersion',
        ));
      }
      count++;
    }
    final rawAuction = decoded['night_auction'];
    if (rawAuction is Map) {
      localNightAuction = NightAuctionState.fromJson(Map<String, dynamic>.from(rawAuction));
    }
    return count;
  }

  Future<String> hotUpdateStrategies({String? customUrl}) async {
    final urls = [
      if (customUrl != null && customUrl.trim().isNotEmpty) customUrl.trim(),
      _cnStrategyUrl,
      _lanStrategyUrl,
      _rawStrategyUrl,
    ];
    Object? lastErr;
    for (final u in urls) {
      final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
      try {
        final req = await client.getUrl(Uri.parse(u)).timeout(const Duration(seconds: 5));
        final resp = await req.close().timeout(const Duration(seconds: 8));
        if (resp.statusCode != 200) {
          lastErr = 'HTTP ${resp.statusCode}';
          continue;
        }
        final body = await utf8.decodeStream(resp).timeout(const Duration(seconds: 8));
        final updated = _applyHotStrategyPayload(body);
        final dir = await getApplicationSupportDirectory();
        await File('${dir.path}/hot_strategies.json').writeAsString(body);
        if (_wsChannel != null && _hasReceivedTqSnapshot) {
          final decoded = jsonDecode(body) as Map<String, dynamic>;
          _sendWs({
            'action': 'sync_adv_strategies',
            'strategies': decoded['strategies'] ?? const [],
          });
        } else if (_isHttpHubConnected) {
          final decoded = jsonDecode(body) as Map<String, dynamic>;
          await _postHubCmd(
            '/sync_adv_strategies',
            jsonEncode({'strategies': decoded['strategies'] ?? const []}),
          );
        }
        notifyListeners();
        return '策略已热更新至 v$strategyVersion（共 $updated 个策略，免重装立即生效）';
      } catch (e) {
        lastErr = e;
      } finally {
        client.close(force: true);
      }
    }
    throw Exception('策略热更新失败: $lastErr');
  }

  Future<void> _loadSavedTheme() async {
    try {
      final dir = await getApplicationSupportDirectory();
      final f = File('${dir.path}/app_theme.json');
      if (await f.exists()) {
        final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
        final idx = (j['preset'] as num?)?.toInt() ?? 0;
        if (idx >= 0 && idx < AppBgPreset.values.length) {
          bgPreset = AppBgPreset.values[idx];
          notifyListeners();
        }
      }
    } catch (_) {}
  }

  Future<void> cycleBgPreset() async {
    final nextIdx = (bgPreset.index + 1) % AppBgPreset.values.length;
    bgPreset = AppBgPreset.values[nextIdx];
    notifyListeners();
    try {
      final dir = await getApplicationSupportDirectory();
      final f = File('${dir.path}/app_theme.json');
      await f.writeAsString(jsonEncode({'preset': nextIdx}));
    } catch (_) {}
  }

  Future<File> _cloudConfigFile() async {
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}/cloud_trading_config.json');
  }

  Future<void> _loadSavedCloudConfig() async {
    try {
      final f = await _cloudConfigFile();
      if (await f.exists()) {
        final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
        final loadedUrl = (j['url'] as String?)?.trim() ?? '';
        tqGatewayUrl = loadedUrl.isNotEmpty ? loadedUrl : defaultCloudGatewayUrl;
        savedCloudUser = j['user'] as String?;
        savedCloudPass = j['pass'] as String?;
        _hasUserSavedCloudConfig = loadedUrl.isNotEmpty &&
            ((savedCloudUser ?? '').trim().isNotEmpty || loadedUrl.contains('token='));
        notifyListeners();
        if (_hasUserSavedCloudConfig && !cloudDesired) {
          unawaited(saveAndConnectCloud(
            url: tqGatewayUrl!,
            username: savedCloudUser,
            password: savedCloudPass,
          ));
        }
      }
    } catch (_) {}
  }

  Future<void> _persistCloudConfig() async {
    try {
      final f = await _cloudConfigFile();
      await f.writeAsString(jsonEncode({
        'url': tqGatewayUrl ?? '',
        'user': savedCloudUser ?? '',
        'pass': savedCloudPass ?? '',
      }));
    } catch (_) {}
  }

  void _seedDefaultStrategies() {
    if (advancedGrids.isNotEmpty) return;
    double qOf(String sym, double fallback) {
      final m = snapshot.quotes.where((q) => q.symbol == sym);
      return m.isNotEmpty ? m.first.lastPrice : fallback;
    }

    AdvancedGridStrategy mk(
      String id,
      String sym,
      String name,
      String dir,
      int step,
      String note, {
      int planLots = 100,
      int sellGap = 7,
      int buyGap = 5,
      bool keepActiveAfterClose = false,
    }) {
      final isLong = dir == 'Long';
      final p = qOf(sym, 3420.0);
      return AdvancedGridStrategy(
        id: id,
        symbol: sym,
        name: name,
        direction: dir,
        planLots: planLots,
        lotsPerOrder: 1,
        gridStepPoints: step,
        sellGap: sellGap,
        buyGap: buyGap,
        gearEnable: true,
        stepWidenEnable: true,
        keepActiveAfterClose: keepActiveAfterClose,
        pxFloor: null,
        pxCeil: null,
        active: false,
        nextOpenPrice: isLong ? p - step : p + step,
        activeSellGap: isLong ? sellGap : buyGap,
        activeBuyGap: isLong ? buyGap : sellGap,
        effectiveStepTicks: step,
        entries: const [],
        pairCount: 0,
        realizedPoints: 0.0,
        lastEvent: note,
      );
    }

    advancedGrids.addAll([
      mk('STR_P_LONG', 'DCE.p2705', 'LongP2705 做多动态网格', 'Long', 4, 'p2705 做多 · 40手 · 步长4点 · 7/8', planLots: 40, sellGap: 8, buyGap: 7),
      mk('STR_P_SHORT', 'DCE.p2705', 'ShortP2705 做空动态网格', 'Short', 5, 'p2705 做空 · 25手 · 步长5点 · 10/10', planLots: 25, sellGap: 10, buyGap: 10),
      mk('STR_Y_LONG', 'DCE.y2705', 'LongY2705 做多动态网格', 'Long', 4, 'y2705 专属 · 2t默认步长'),
      mk('STR_Y_SHORT', 'DCE.y2705', 'ShortY2705 做空动态网格', 'Short', 4, 'y2705 专属 · 2t默认步长'),
      mk(
        'STR_AG_LONG',
        'SHFE.ag2703',
        'ag2703 白银20手做多(震荡脉冲)',
        'Long',
        10,
        'ag2703 20手主力 · 10t/12.5bp+ATR · 底部震荡脉冲版',
        planLots: 20,
        sellGap: 17,
        buyGap: 12,
      ),
      mk(
        'STR_AG_SHORT',
        'SHFE.ag2703',
        'ag2703 白银20手做空(震荡脉冲)',
        'Short',
        10,
        'ag2703 20手主力 · 对称档位17/12t+ATR · 底部震荡脉冲版',
        planLots: 20,
        sellGap: 17,
        buyGap: 12,
      ),
      mk(
        'STR_AG15_LONG',
        'SHFE.ag2703',
        'ag2703 白银15手做多(宽格低回撤)',
        'Long',
        12,
        'ag2703 15手低回撤 · 12t/15bp+ATR · 底部震荡脉冲版',
        planLots: 15,
        sellGap: 20,
        buyGap: 14,
      ),
      mk(
        'STR_AG15_SHORT',
        'SHFE.ag2703',
        'ag2703 白银15手做空(宽格低回撤)',
        'Short',
        12,
        'ag2703 15手低回撤 · 对称档位20/14t+ATR · 底部震荡脉冲版',
        planLots: 15,
        sellGap: 20,
        buyGap: 14,
      ),
      mk(
        'STR_OI_LONG',
        'CZCE.OI705',
        'OI705 菜籽油20手做多(紧凑活跃)',
        'Long',
        12,
        'OI705 20手紧凑活跃 · 12t/12.5bp+ATR · 5d/25d均线150bp过滤',
        planLots: 20,
        sellGap: 20,
        buyGap: 14,
        keepActiveAfterClose: true,
      ),
      mk(
        'STR_OI_SHORT',
        'CZCE.OI705',
        'OI705 菜籽油20手做空(紧凑活跃)',
        'Short',
        12,
        'OI705 20手紧凑活跃 · 对称档位20/14t+ATR · 5d/25d均线150bp过滤',
        planLots: 20,
        sellGap: 20,
        buyGap: 14,
        keepActiveAfterClose: true,
      ),
      mk(
        'STR_OI15_LONG',
        'CZCE.OI705',
        'OI705 菜籽油15手做多(超宽低回撤)',
        'Long',
        20,
        'OI705 15手低回撤 · 20t/21bp+ATR · 5d/25d均线150bp过滤',
        planLots: 15,
        sellGap: 40,
        buyGap: 28,
        keepActiveAfterClose: true,
      ),
      mk(
        'STR_OI15_SHORT',
        'CZCE.OI705',
        'OI705 菜籽油15手做空(超宽低回撤)',
        'Short',
        20,
        'OI705 15手低回撤 · 对称档位40/28t+ATR · 5d/25d均线150bp过滤',
        planLots: 15,
        sellGap: 40,
        buyGap: 28,
        keepActiveAfterClose: true,
      ),
    ]);
    _advGridSeq = 10;
  }

  void _seedDefaultNightAuction() {
    const syms = ['DCE.y2701', 'DCE.y2705', 'DCE.y2709', 'DCE.p2701', 'DCE.p2705', 'DCE.p2709'];
    localNightAuction = NightAuctionState(
      items: syms
          .map((s) => NightAuctionItem(symbol: s, buyOff: -40, sellOff: 20, lots: 5, enabled: true))
          .toList(),
      msg: '未启动 —— 点「启动竞价」备战（20:55:01 挂单 · 21:00:00 撤单 · 60秒清仓）',
    );
  }

  Future<void> _loadSavedNightAuctionConfig() async {
    try {
      final dir = await getApplicationSupportDirectory();
      final f = File('${dir.path}/night_auction_config.json');
      if (await f.exists()) {
        final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
        localNightAuction = NightAuctionState.fromJson(j).copyWith(
          running: false,
          ctrlState: 'stopped',
          phase: 'idle',
        );
        _hasLocalAuctionConfig = true;
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<void> _persistNightAuctionConfig(NightAuctionState st) async {
    try {
      final dir = await getApplicationSupportDirectory();
      await File('${dir.path}/night_auction_config.json').writeAsString(jsonEncode(st.toConfigJson()));
    } catch (_) {}
  }

  Future<void> refreshNightAuctionQuotes() async {
    if (_isHttpHubConnected) {
      await _pollHttpHubOnce();
    }
  }

  Future<void> setAuctionManualPreClose(
    String symbol,
    double? price, {
    String session = 'night',
  }) async {
    final cur = session == 'morning'
        ? (nightAuction.morning ?? nightAuction)
        : (nightAuction.night ?? nightAuction);
    final nextItems = cur.items.map((it) {
      if (it.symbol != symbol) return it;
      final cleanPx = (price != null && price > 0) ? price : null;
      return it.copyWith(
        manualPreClose: cleanPx,
        clearManualPreClose: cleanPx == null,
        preClose: cleanPx ?? it.preClose,
        buyStart: cleanPx != null ? cleanPx + it.buyOff : it.buyStart,
        sellStart: cleanPx != null ? cleanPx + it.sellOff : it.sellStart,
      );
    }).toList();
    final updated = cur.copyWith(items: nextItems);
    await saveNightAuctionConfig(updated, session: session);
  }

  Future<void> startNightAuction({String session = 'night'}) async {
    if (isTqConnected && cloudNightAuction != null) {
      cloudNightAuction = cloudNightAuction!.copyWith(
        running: true,
        ctrlState: 'running',
        msg: '同步启动${session == 'morning' ? '早盘' : '夜盘'}竞价...',
      );
      notifyListeners();
    }
    if (_isHttpHubConnected) {
      await _postHubCmd('/auction/start', jsonEncode({'session': session}));
      return;
    }
    if (_wsChannel != null && _hasReceivedTqSnapshot) {
      _sendWs({'action': 'auction_start', 'session': session});
      return;
    }
    localNightAuction = localNightAuction.copyWith(
      running: true,
      ctrlState: 'running',
      phase: 'idle',
      msg: '本地已备战 · 等待 ${localNightAuction.placeTime} 挂单',
    );
    notifyListeners();
    await refreshNightAuctionQuotes();
  }

  Future<void> stopNightAuction({String session = 'night'}) async {
    if (isTqConnected && cloudNightAuction != null) {
      cloudNightAuction = cloudNightAuction!.copyWith(
        running: false,
        ctrlState: 'stopped',
        msg: '同步停止${session == 'morning' ? '早盘' : '夜盘'}竞价...',
      );
      notifyListeners();
    }
    if (_isHttpHubConnected) {
      await _postHubCmd('/auction/stop', jsonEncode({'session': session}));
      return;
    }
    if (_wsChannel != null && _hasReceivedTqSnapshot) {
      _sendWs({'action': 'auction_stop', 'session': session});
      return;
    }
    localNightAuction = localNightAuction.copyWith(
      running: false,
      ctrlState: 'stopped',
      phase: 'idle',
      msg: '已撤单停止，回到待命',
    );
    notifyListeners();
  }

  Future<void> saveNightAuctionConfig(NightAuctionState next, {String session = 'night'}) async {
    if (session == 'night') {
      localNightAuction = next;
      _hasLocalAuctionConfig = true;
      _pushedLocalAuctionOnce = true;
    }
    if (isTqConnected && cloudNightAuction != null) {
      cloudNightAuction = session == 'morning'
          ? cloudNightAuction!.copyWith(morning: next)
          : next.copyWith(morning: cloudNightAuction!.morning, night: next);
    }
    notifyListeners();
    if (session == 'night') {
      await _persistNightAuctionConfig(next);
    }
    final cfgPayload = next.toConfigJson(sessionOverride: session);
    if (_isHttpHubConnected) {
      await _postHubCmd('/auction/config', jsonEncode(cfgPayload));
      return;
    }
    if (_wsChannel != null && _hasReceivedTqSnapshot) {
      _sendWs({'action': 'auction_save_config', 'config': cfgPayload});
      return;
    }
    await refreshNightAuctionQuotes();
  }

  void _applyCloudNightAuction(NightAuctionState incoming) {
    if (!_hasLocalAuctionConfig) {
      cloudNightAuction = incoming;
      return;
    }
    if (!_pushedLocalAuctionOnce) {
      _pushedLocalAuctionOnce = true;
      final cfgJson = localNightAuction.toConfigJson();
      if (_isHttpHubConnected) {
        _postHubCmd('/auction/config', jsonEncode(cfgJson));
      } else if (_wsChannel != null && _hasReceivedTqSnapshot) {
        _sendWs({'action': 'auction_save_config', 'config': cfgJson});
      }
    }
    final localByShort = <String, NightAuctionItem>{};
    for (final li in localNightAuction.items) {
      final key = li.symbol.contains('.') ? li.symbol.split('.').last : li.symbol;
      localByShort[key] = li;
    }
    final mergedItems = <NightAuctionItem>[];
    final seen = <String>{};
    for (final ci in incoming.items) {
      final key = ci.symbol.contains('.') ? ci.symbol.split('.').last : ci.symbol;
      seen.add(key);
      final li = localByShort[key];
      if (li == null) {
        mergedItems.add(ci);
      } else {
        final pc = ci.placedPc ?? ci.preClose;
        mergedItems.add(ci.copyWith(
          enabled: li.enabled,
          buyOff: li.buyOff,
          sellOff: li.sellOff,
          step: li.step,
          levels: li.levels,
          lots: li.lots,
          buyStart: (!ci.placed && pc != null) ? pc + li.buyOff : ci.buyStart,
          sellStart: (!ci.placed && pc != null) ? pc + li.sellOff : ci.sellStart,
        ));
      }
    }
    for (final li in localNightAuction.items) {
      final key = li.symbol.contains('.') ? li.symbol.split('.').last : li.symbol;
      if (!seen.contains(key)) {
        mergedItems.add(li);
      }
    }
    cloudNightAuction = incoming.copyWith(
      placeTime: localNightAuction.placeTime,
      openTime: localNightAuction.openTime,
      deadlineSec: localNightAuction.deadlineSec,
      step: localNightAuction.step,
      levels: localNightAuction.levels,
      exits: localNightAuction.exits,
      split: localNightAuction.split,
      items: mergedItems,
    );
  }

  void simulateNightAuctionRound() {
    var totalPnl = 0.0;
    final simItems = <NightAuctionItem>[];
    for (var i = 0; i < localNightAuction.items.length; i++) {
      final it = localNightAuction.items[i];
      if (!it.enabled) {
        simItems.add(it);
        continue;
      }
      final pc = it.preClose ?? (it.symbol.contains('y27') ? 8350.0 : 8950.0);
      final buyStart = pc + it.buyOff;
      final sellStart = pc + it.sellOff;
      if (i % 2 == 0) {
        final filled = it.lots;
        final closeP1 = buyStart + (localNightAuction.exits.isNotEmpty ? localNightAuction.exits[0] : 7.0);
        final tpVol = min(filled, localNightAuction.split.isNotEmpty ? localNightAuction.split[0] : 2);
        final stopVol = filled - tpVol;
        final stopPx = buyStart - 4.0;
        final closeAvg = (closeP1 * tpVol + stopPx * stopVol) / max(1, filled);
        final pnl = (closeAvg - buyStart) * filled;
        totalPnl += pnl;
        simItems.add(it.copyWith(
          preClose: pc,
          placedPc: pc,
          buyStart: buyStart,
          sellStart: sellStart,
          last: stopPx,
          placed: true,
          opened: true,
          finished: true,
          aliveOrders: 0,
          buySummary: NightAuctionSideSummary(n: 1, filled: filled, closed: filled, openAvg: buyStart, closeAvg: double.parse(closeAvg.toStringAsFixed(2))),
          sellSummary: const NightAuctionSideSummary(),
          msg: '模拟演练：开盘成交 $filled手，+7平$tpVol手 + 60s清仓$stopVol手',
        ));
      } else {
        final filled = it.lots;
        final closeP1 = sellStart - (localNightAuction.exits.isNotEmpty ? localNightAuction.exits[0] : 7.0);
        final pnl = (sellStart - closeP1) * filled;
        totalPnl += pnl;
        simItems.add(it.copyWith(
          preClose: pc,
          placedPc: pc,
          buyStart: buyStart,
          sellStart: sellStart,
          last: closeP1,
          placed: true,
          opened: true,
          finished: true,
          aliveOrders: 0,
          buySummary: const NightAuctionSideSummary(),
          sellSummary: NightAuctionSideSummary(n: 1, filled: filled, closed: filled, openAvg: sellStart, closeAvg: closeP1),
          msg: '模拟演练：卖梯首档成交并全部止盈',
        ));
      }
    }
    localNightAuction = localNightAuction.copyWith(
      running: false,
      ctrlState: 'done',
      phase: 'done',
      pnlPoints: double.parse(totalPnl.toStringAsFixed(1)),
      items: simItems,
      msg: '模拟演练结束：净盈亏 ${totalPnl >= 0 ? '+' : ''}${totalPnl.toStringAsFixed(1)} 点×手，已清仓让位网格',
    );
    notifyListeners();
  }

  void _lockAdvGridLocal(String id, {Duration duration = const Duration(seconds: 3)}) {
    _advGridLocalLockUntil[id] = DateTime.now().add(duration);
  }

  List<AdvancedGridStrategy> _mergeIncomingCloudStrategies(
    List<AdvancedGridStrategy> incoming,
  ) {
    final now = DateTime.now();
    _advGridDeletedUntil.removeWhere((_, exp) => now.isAfter(exp));
    _advGridLocalLockUntil.removeWhere(
      (id, exp) => now.isAfter(exp) && !_advGridParamTimers.containsKey(id),
    );
    final localById = <String, AdvancedGridStrategy>{
      for (final g in cloudStrategies) g.id: g,
    };
    final out = <AdvancedGridStrategy>[];
    for (final g in incoming) {
      if (_advGridDeletedUntil.containsKey(g.id)) continue;
      final local = localById[g.id];
      final locked = _advGridParamTimers.containsKey(g.id) ||
          _advGridLocalLockUntil.containsKey(g.id);
      if (local != null && locked) {
        out.add(g.copyWith(
          name: local.name,
          symbol: local.symbol,
          direction: local.direction,
          planLots: local.planLots,
          lotsPerOrder: local.lotsPerOrder,
          gridStepPoints: local.gridStepPoints,
          sellGap: local.sellGap,
          buyGap: local.buyGap,
          gearEnable: local.gearEnable,
          stepWidenEnable: local.stepWidenEnable,
          rollEnable: local.rollEnable,
          rollPoolPct: local.rollPoolPct,
          rearrangeEnable: local.rearrangeEnable,
          rearrangeFullEnable: local.rearrangeFullEnable,
          noFillRearrangeSec: local.noFillRearrangeSec,
          autoSessionEnable: local.autoSessionEnable,
          keepActiveAfterClose: local.keepActiveAfterClose,
          overboughtGuardEnable: local.overboughtGuardEnable,
          pxFloor: local.pxFloor,
          pxCeil: local.pxCeil,
          clearFloor: local.pxFloor == null,
          clearCeil: local.pxCeil == null,
          active: local.active,
        ));
      } else {
        out.add(g);
      }
    }
    return out;
  }

  void updateAdvancedGrid(String id, AdvancedGridStrategy updated, {bool commit = true}) {
    if (_isHttpHubConnected || cloudDesired) {
      final cIdx = cloudStrategies.indexWhere((g) => g.id == id);
      if (cIdx >= 0) cloudStrategies[cIdx] = updated;
      _lockAdvGridLocal(id);
      notifyListeners();
      _advGridParamTimers.remove(id)?.cancel();
      if (!commit) return;
      _postHubCmd('/params', jsonEncode(updated.toJson()), strategyId: id);
      return;
    }
    if (_wsChannel != null && _hasReceivedTqSnapshot) {
      final cIdx = cloudStrategies.indexWhere((g) => g.id == id);
      if (cIdx >= 0) cloudStrategies[cIdx] = updated;
      _lockAdvGridLocal(id);
      notifyListeners();
      _advGridParamTimers.remove(id)?.cancel();
      if (!commit) return;
      _sendWs({'action': 'update_adv_grid', 'strategy': updated.toJson()});
      return;
    }
    final idx = advancedGrids.indexWhere((g) => g.id == id);
    if (idx < 0) return;
    final (sGap, bGap) = _resolveGear(updated, updated.heldLots);
    final effStep = _resolveStepTicks(updated, updated.heldLots);
    advancedGrids[idx] = updated.copyWith(
      activeSellGap: sGap,
      activeBuyGap: bGap,
      effectiveStepTicks: effStep,
    );
    notifyListeners();
  }

  Map<String, dynamic> quickBacktestAdvancedGrid(String id) {
    final allStrats = [...cloudStrategies, ...advancedGrids];
    final g = allStrats.firstWhere((e) => e.id == id);
    final iMatches = snapshot.instruments.where((e) => e.symbol == g.symbol);
    final qMatches = snapshot.quotes.where((q) => q.symbol == g.symbol);
    final tick = iMatches.isNotEmpty ? iMatches.first.tickSize : 1.0;
    final startP = qMatches.isNotEmpty ? qMatches.first.lastPrice : 3420.0;
    var p = startP;
    final rng = Random(DateTime.now().millisecondsSinceEpoch);
    final isLong = g.direction == 'Long';
    final entries = <AdvancedGridEntry>[];
    final initStep = max(tick, _roundToTick(g.gridStepPoints.toDouble(), tick));
    var nextOpen = _roundToTick(isLong ? p - initStep : p + initStep, tick);
    var pairs = 0;
    var pts = 0.0;
    var maxHeld = 0;
    final gears = <String>{};

    for (var t = 0; t < 500; t++) {
      p = _roundToTick(
        max(tick * 10, p + (startP - p) * 0.014 + (rng.nextDouble() - 0.5) * tick * 4.8),
        tick,
      );
      final remain = <AdvancedGridEntry>[];
      for (final e in entries) {
        if (isLong ? p >= e.targetClosePrice : p <= e.targetClosePrice) {
          pairs++;
          pts += (isLong ? (p - e.entryPrice) : (e.entryPrice - p)) * e.volume;
          final heldNow = remain.fold<int>(0, (s, x) => s + x.volume);
          final (sg, bg) = _resolveGear(g, heldNow);
          final refill = isLong ? bg : sg;
          final rawRefill = _roundToTick(isLong ? p - refill * tick : p + refill * tick, tick);
          nextOpen = _nextEmptyOpenPrice(rawRefill, isLong, initStep, tick, remain);
        } else {
          remain.add(e);
        }
      }
      entries
        ..clear()
        ..addAll(remain);
      final held = entries.fold<int>(0, (s, x) => s + x.volume);
      if (held > maxHeld) maxHeld = held;
      final (sg, bg) = _resolveGear(g, held);
      gears.add('$sg/$bg');
      final inBand = (g.pxFloor == null || p >= g.pxFloor!) &&
          (g.pxCeil == null || p <= g.pxCeil!);
      if (inBand && held + g.lotsPerOrder <= g.planLots) {
        final nextStepPts = max(tick, _roundToTick(g.gridStepPoints.toDouble(), tick)) +
            (_resolveStepTicks(g, held) - g.gridStepPoints) * tick;
        if (_countEntriesAtPrice(entries, nextOpen, tick) >= 2) {
          nextOpen = _nextEmptyOpenPrice(nextOpen, isLong, nextStepPts, tick, entries);
        }
        if ((isLong ? p <= nextOpen : p >= nextOpen) && _countEntriesAtPrice(entries, p, tick) < 2) {
          final closeGap = isLong ? sg : bg;
          final rawClose = _roundToTick(isLong ? p + closeGap * tick : p - closeGap * tick, tick);
          final tc = _nextEmptyClosePrice(rawClose, isLong, tick, entries);
          entries.add(AdvancedGridEntry(id: t, entryPrice: p, targetClosePrice: tc, volume: g.lotsPerOrder));
          final afterStepPts = max(tick, _roundToTick(g.gridStepPoints.toDouble(), tick)) +
              (_resolveStepTicks(g, held + g.lotsPerOrder) - g.gridStepPoints) * tick;
          nextOpen = _nextEmptyOpenPrice(isLong ? p - afterStepPts : p + afterStepPts, isLong, afterStepPts, tick, entries);
        }
      }
    }
    final floatPts = entries.fold<double>(
      0.0,
      (s, e) => s + (isLong ? (p - e.entryPrice) : (e.entryPrice - p)) * e.volume,
    );
    return {
      'pairs': pairs,
      'pts': pts,
      'floatPts': floatPts,
      'maxHeld': maxHeld,
      'remainHeld': entries.fold<int>(0, (s, x) => s + x.volume),
      'gears': gears.join(' → '),
    };
  }

  String get backendLabel => quoteStatusLabel;

  bool get hasSavedCloudConfig =>
      _hasUserSavedCloudConfig &&
      tqGatewayUrl != null &&
      tqGatewayUrl!.trim().isNotEmpty;

  Future<void> saveAndConnectCloud({
    required String url,
    String? username,
    String? password,
  }) async {
    tqGatewayUrl = url.trim();
    savedCloudUser = username?.trim();
    savedCloudPass = password?.trim();
    _hasUserSavedCloudConfig = tqGatewayUrl!.isNotEmpty &&
        ((savedCloudUser ?? '').isNotEmpty || tqGatewayUrl!.contains('token='));
    await _persistCloudConfig();
    cloudDesired = true;
    if (tqGatewayUrl!.startsWith('http://') || tqGatewayUrl!.startsWith('https://')) {
      await _connectHttpHub(tqGatewayUrl!);
    } else {
      await connectTqGateway(
        tqGatewayUrl!,
        username: savedCloudUser,
        password: savedCloudPass,
      );
    }
  }

  Future<void> turnOffCloudTrading() async {
    cloudDesired = false;
    tqStatusMessage = null;
    await disconnectTqGateway();
  }

  Uri _buildHubUri(String rawBase, String targetPath) {
    final u = Uri.parse(rawBase.trim());
    final qp = Map<String, String>.from(u.queryParameters);
    return u.replace(path: targetPath, queryParameters: qp.isEmpty ? null : qp);
  }

  String _matchOrNormalizeCloudSymbol(String rawNameOrInst) {
    final lower = rawNameOrInst.toLowerCase();
    for (final inst in snapshot.instruments) {
      final code = inst.symbol.contains('.')
          ? inst.symbol.split('.').last.toLowerCase()
          : inst.symbol.toLowerCase();
      if (lower.contains(code)) return inst.symbol;
    }
    if (lower.contains('spc') || (lower.contains('y27') && lower.contains('p27'))) {
      return 'SPC y2705&p2705';
    }
    return selectedSymbol;
  }

  void setAppBackground(bool inBg) {
    _appInBackground = inBg;
    if (!inBg) {
      _hubConsecutiveFailures = 0;
      if (cloudDesired && tqGatewayUrl != null) {
        if (tqGatewayUrl!.startsWith('http://') || tqGatewayUrl!.startsWith('https://')) {
          unawaited(_pollHttpHubOnce());
        } else if (_wsChannel == null) {
          unawaited(connectTqGateway(
            tqGatewayUrl!,
            username: savedCloudUser,
            password: savedCloudPass,
          ));
        }
      }
    }
  }

  Future<void> _connectHttpHub(String rawUrl) async {
    await disconnectTqGateway();
    cloudDesired = true;
    _hubConsecutiveFailures = 0;
    tqGatewayUrl = rawUrl;
    tqStatusMessage = '正在连接 8766 云端合一页...';
    notifyListeners();

    await _pollHttpHubOnce();
    _httpHubTimer = Timer.periodic(const Duration(milliseconds: 1200), (_) {
      if (!cloudDesired || _appInBackground) return;
      _pollHttpHubOnce();
    });
  }

  Future<void> _pollHttpHubOnce() async {
    if (_pollingHub || _appInBackground || tqGatewayUrl == null) return;
    _pollingHub = true;
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      var uri = _buildHubUri(tqGatewayUrl!, '/hubstate');
      var req = await client.getUrl(uri);
      var resp = await req.close();
      if (resp.statusCode == 401) {
        tqStatusMessage = '云端鉴权失败(401)：请检查链接中的 ?token= 是否正确';
        _isHttpHubConnected = false;
        notifyListeners();
        return;
      }
      var body = await resp.transform(utf8.decoder).join();
      var decoded = jsonDecode(body) as Map<String, dynamic>;

      _cloudAccountMode = decoded['account_mode'] as String?;
      _cloudBrokerLabel = decoded['broker_label'] as String?;
      if (decoded.containsKey('has_live_config')) {
        _cloudHasLiveConfig = decoded['has_live_config'] == true;
      }
      if (decoded.containsKey('has_kq_config')) {
        _cloudHasKqConfig = decoded['has_kq_config'] == true;
      }

      final rawAuction = decoded['night_auction'];
      if (rawAuction is Map) {
        _applyCloudNightAuction(NightAuctionState.fromJson(Map<String, dynamic>.from(rawAuction)));
      }

      final incomingRev = (decoded['state_rev'] as num?)?.toInt() ?? 0;
      final rawAdv = decoded['advanced_grids'];
      if (rawAdv is List && (rawAdv.isNotEmpty || decoded.containsKey('advanced_grids'))) {
        final rawInst = decoded['instruments'] as List?;
        final rawQuotes = decoded['quotes'] as List?;
        final rawKlines = decoded['klines'] as Map<String, dynamic>?;
        final rawAcc = decoded['account'] as Map<String, dynamic>?;
        final rawPos = decoded['positions'] as List?;
        final rawOrd = decoded['orders'] as List?;
        final rawTrades = decoded['trades'] as List?;

        if (rawInst != null && rawInst.isNotEmpty) {
          _cloudInstruments = rawInst.whereType<Map>().map((e) => Instrument.fromJson(Map<String, dynamic>.from(e))).toList();
        }
        if (rawQuotes != null && rawQuotes.isNotEmpty) {
          _cloudQuotes = rawQuotes.whereType<Map>().map((e) => QuoteTick.fromJson(Map<String, dynamic>.from(e))).toList();
        }
        if (rawKlines != null && rawKlines.isNotEmpty) {
          final parsedK = <String, List<KlineBar>>{};
          rawKlines.forEach((k, v) {
            if (v is List) {
              parsedK[k] = v.whereType<Map>().map((e) => KlineBar.fromJson(Map<String, dynamic>.from(e))).toList();
            }
          });
          _cloudKlines = parsedK;
        }
        if (rawAcc != null) {
          _cloudAccount = AccountSummary.fromJson(rawAcc);
        }
        if (rawPos != null) {
          _cloudPositions = rawPos.whereType<Map>().map((e) => PositionRecord.fromJson(Map<String, dynamic>.from(e))).toList();
        }
        if (rawOrd != null) {
          _cloudOrders = rawOrd.whereType<Map>().map((e) => OrderRecord.fromJson(Map<String, dynamic>.from(e))).toList();
        }
        if (rawTrades != null) {
          _cloudTrades = rawTrades
              .whereType<Map>()
              .map((e) => OrderRecord(
                    id: '${e['id'] ?? ''}',
                    symbol: '${e['symbol'] ?? ''}',
                    side: '${e['side'] ?? 'Buy'}',
                    offset: '${e['offset'] ?? 'Open'}',
                    priceMode: 'Limit',
                    price: (e['price'] as num?)?.toDouble() ?? 0.0,
                    volume: (e['volume'] as num?)?.toInt() ?? 0,
                    filledVolume: (e['volume'] as num?)?.toInt() ?? 0,
                    filledPrice: (e['price'] as num?)?.toDouble() ?? 0.0,
                    status: 'Filled',
                    source: '${e['source'] ?? 'live'}',
                    message: '${e['time'] ?? '已成交'}',
                  ))
              .toList();
        }
        if (_hubCmdInFlight == 0 && (incomingRev == 0 || incomingRev >= _cloudStateRev)) {
          if (incomingRev > _cloudStateRev) _cloudStateRev = incomingRev;
          final parsedAdv = rawAdv
              .whereType<Map>()
              .map((e) => AdvancedGridStrategy.fromJson(Map<String, dynamic>.from(e)))
              .toList();
          cloudStrategies = _mergeIncomingCloudStrategies(parsedAdv);
        }
        _hubConsecutiveFailures = 0;
        _isHttpHubConnected = true;
        tqStatusMessage = null;
        _mergeCloudIntoSnapshot();
        notifyListeners();
        return;
      }

      List peers = (decoded['peers'] as List?) ?? const [];
      if (peers.isEmpty) {
        // Fallback to single-strategy /state endpoint
        final stUri = _buildHubUri(tqGatewayUrl!, '/state');
        final stReq = await client.getUrl(stUri);
        final stResp = await stReq.close();
        if (stResp.statusCode == 200) {
          final stMap = jsonDecode(await stResp.transform(utf8.decoder).join()) as Map<String, dynamic>;
          if (stMap.containsKey('direction') || stMap.containsKey('spread')) {
            peers = [
              {'port': 0, 'name': stMap['name'] ?? '云端策略', 'state': stMap}
            ];
          }
        }
      }

      AccountSummary? acct;
      final posOut = <PositionRecord>[];
      final ordOut = <OrderRecord>[];
      final stratOut = <AdvancedGridStrategy>[];
      final seenPosKeys = <String>{};

      for (final p in peers) {
        final pm = p as Map<String, dynamic>;
        final port = (pm['port'] as num?)?.toInt() ?? 0;
        final st = pm['state'] as Map<String, dynamic>?;
        if (st == null) continue;

        final name = '${st['name'] ?? pm['name'] ?? '云端策略'}';
        final sym = _matchOrNormalizeCloudSymbol(name);
        _hubSymbolPort[sym] = port;

        final spreadPx = (st['spread'] as num?)?.toDouble() ?? currentQuote.lastPrice;
        final isShort = '${st['direction']}'.toLowerCase() == 'short';

        // Account summary
        final rawAcc = st['account'] as Map<String, dynamic>?;
        if (rawAcc != null && acct == null) {
          final eq = (rawAcc['equity'] as num?)?.toDouble() ?? 0.0;
          final av = (rawAcc['available'] as num?)?.toDouble() ?? 0.0;
          final td = (rawAcc['today_pnl'] as num?)?.toDouble() ?? 0.0;
          acct = AccountSummary(
            initialBalance: eq - td,
            balance: eq,
            equity: eq,
            available: av,
            marginUsed: max(0.0, eq - av),
            unrealizedPnl: td,
            realizedPnl: td,
            commission: 0.0,
          );
        }

        // Account positions
        final ap = st['acc'] as Map<String, dynamic>?;
        if (ap != null) {
          final lVol = (ap['long'] as num?)?.toInt() ?? 0;
          final sVol = (ap['short'] as num?)?.toInt() ?? 0;
          final lAvg = (ap['long_avg'] as num?)?.toDouble() ?? spreadPx;
          final sAvg = (ap['short_avg'] as num?)?.toDouble() ?? spreadPx;
          if (lVol > 0 && seenPosKeys.add('$sym|Long')) {
            posOut.add(PositionRecord(
              symbol: sym,
              direction: 'Long',
              volume: lVol,
              avgPrice: lAvg,
              lastPrice: spreadPx,
              unrealizedPnl: (spreadPx - lAvg) * 10 * lVol,
              marginUsed: 0,
            ));
          }
          if (sVol > 0 && seenPosKeys.add('$sym|Short')) {
            posOut.add(PositionRecord(
              symbol: sym,
              direction: 'Short',
              volume: sVol,
              avgPrice: sAvg,
              lastPrice: spreadPx,
              unrealizedPnl: (sAvg - spreadPx) * 10 * sVol,
              marginUsed: 0,
            ));
          }
        }

        // Orders on ladder
        final rawOrders = (st['orders'] as List?) ?? const [];
        var oIdx = 1;
        for (final ro in rawOrders) {
          final om = ro as Map<String, dynamic>;
          final volLeft = (om['vol_left'] as num?)?.toInt() ?? (om['volume'] as num?)?.toInt() ?? 0;
          if (volLeft <= 0) continue;
          ordOut.add(OrderRecord(
            id: '$port-${oIdx++}',
            symbol: sym,
            side: '${om['direction']}'.toUpperCase() == 'BUY' ? 'Buy' : 'Sell',
            offset: '${om['offset']}'.toUpperCase() == 'OPEN' ? 'Open' : 'Close',
            priceMode: 'Limit',
            price: (om['price'] as num?)?.toDouble() ?? spreadPx,
            volume: (om['volume'] as num?)?.toInt() ?? volLeft,
            filledVolume: 0,
            filledPrice: 0,
            status: 'Working',
            source: '云:${om['tag'] ?? name}',
            message: '在场挂单 ×$volLeft',
          ));
        }

        // Map cloud strategy state
        final gearList = st['gear'] as List?;
        final sg = gearList != null && gearList.isNotEmpty ? (gearList[0] as num).toInt() : 7;
        final bg = gearList != null && gearList.length > 1 ? (gearList[1] as num).toInt() : 6;
        final held = ((st['open_pairs'] as num?)?.toInt() ?? (st['net'] as num?)?.toInt() ?? 0).abs();
        final plan = (st['plan'] as num?)?.toInt() ?? 10;

        stratOut.add(AdvancedGridStrategy(
          id: 'CLOUD_$port',
          symbol: sym,
          name: '☁️ $name',
          direction: isShort ? 'Short' : 'Long',
          planLots: max(1, plan),
          lotsPerOrder: 1,
          gridStepPoints: ((st['tick'] as num?)?.toDouble() ?? 2.0).round(),
          sellGap: sg,
          buyGap: bg,
          gearEnable: true,
          stepWidenEnable: true,
          pxFloor: ((st['px_floor'] as num?)?.toDouble() ?? 0) != 0 ? (st['px_floor'] as num).toDouble() : null,
          pxCeil: ((st['px_ceil'] as num?)?.toDouble() ?? 0) != 0 ? (st['px_ceil'] as num).toDouble() : null,
          active: true,
          nextOpenPrice: spreadPx,
          activeSellGap: sg,
          activeBuyGap: bg,
          effectiveStepTicks: ((st['tick'] as num?)?.toDouble() ?? 2.0).round(),
          entries: List.generate(
            held,
            (k) => AdvancedGridEntry(id: k, entryPrice: spreadPx, targetClosePrice: spreadPx, volume: 1),
          ),
          pairCount: (st['pair_count'] as num?)?.toInt() ?? 0,
          realizedPoints: (st['realized_points'] as num?)?.toDouble() ?? 0.0,
          rollAccPts: (st['roll_pool'] as num?)?.toDouble() ?? 0.0,
          rollNeedPts: (st['roll_need'] as num?)?.toDouble() ?? 0.0,
          lastEvent: '云端实时同步 · 行情 ${st['qts'] ?? st['ts'] ?? ''}',
        ));
      }

      _cloudAccount = acct;
      _cloudPositions = posOut;
      _cloudOrders = ordOut;
      cloudStrategies = _mergeIncomingCloudStrategies(stratOut);
      _hubConsecutiveFailures = 0;
      _isHttpHubConnected = true;
      tqStatusMessage = null;
      _mergeCloudIntoSnapshot();
      notifyListeners();
    } catch (e) {
      _hubConsecutiveFailures++;
      // 偶发 1~2 次切网/切后台超时不闪回本地模拟，连续 3 次失败才降级提示
      if (_hubConsecutiveFailures >= 3) {
        tqStatusMessage = '云端重连中: $e';
        _isHttpHubConnected = false;
        notifyListeners();
      }
    } finally {
      client.close();
      _pollingHub = false;
    }
  }

  void _mergeCloudIntoSnapshot() {
    if (!_isHttpHubConnected) return;
    final base = _localBackend.getSnapshot();
    snapshot = EngineSnapshot(
      instruments: _cloudInstruments ?? base.instruments,
      quotes: _cloudQuotes ?? base.quotes,
      klines: _cloudKlines ?? base.klines,
      account: _cloudAccount ?? base.account,
      positions: _cloudPositions,
      orders: _cloudOrders,
      trades: _cloudTrades,
      grids: base.grids,
      advancedGrids: cloudStrategies,
      nightAuction: cloudNightAuction,
      accountMode: _cloudAccountMode,
      brokerLabel: _cloudBrokerLabel,
    );
  }

  Future<void> _postDirectPeerCmd(int port, String path, String body) async {
    if (tqGatewayUrl == null) return;
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      final base = Uri.parse(tqGatewayUrl!.trim());
      final targetUri = base.replace(
        port: port > 0 ? port : base.port,
        path: path,
      );
      final req = await client.postUrl(targetUri);
      final bytes = utf8.encode(body);
      req.headers.set('Content-Type', 'text/plain; charset=utf-8');
      req.contentLength = bytes.length;
      req.add(bytes);
      final resp = await req.close();
      await resp.drain<void>();
      await _pollHttpHubOnce();
    } catch (_) {
    } finally {
      client.close();
    }
  }

  Future<void> _postHubCmd(
    String path,
    String body, {
    String? symbol,
    String? strategyId,
  }) async {
    if (tqGatewayUrl == null) return;
    final dynamic target = (strategyId != null && strategyId.isNotEmpty)
        ? (strategyId.startsWith('CLOUD_')
            ? (int.tryParse(strategyId.replaceFirst('CLOUD_', '')) ?? 0)
            : strategyId)
        : (_hubSymbolPort[symbol ?? selectedSymbol] ?? 0);
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    _hubCmdInFlight++;
    try {
      final uri = _buildHubUri(tqGatewayUrl!, '/hubcmd');
      final req = await client.postUrl(uri);
      final bytes = utf8.encode(jsonEncode({
        'target': target,
        'path': path,
        'body': body,
      }));
      req.headers.set('Content-Type', 'application/json; charset=utf-8');
      req.contentLength = bytes.length;
      req.add(bytes);
      final resp = await req.close();
      final raw = await resp.transform(utf8.decoder).join();
      if (resp.statusCode != 200) {
        tqStatusMessage = '云端指令失败(${resp.statusCode}): $raw';
        notifyListeners();
        return;
      }
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          if (decoded['ok'] == false) {
            tqStatusMessage = '${decoded['error'] ?? decoded['message'] ?? '云端指令未生效'}';
            notifyListeners();
            return;
          }
          final ackRev = (decoded['state_rev'] as num?)?.toInt() ?? 0;
          final ackAdv = decoded['advanced_grids'];
          if (ackRev >= _cloudStateRev && ackAdv is List) {
            if (ackRev > _cloudStateRev) _cloudStateRev = ackRev;
            cloudStrategies = ackAdv
                .whereType<Map>()
                .map((e) => AdvancedGridStrategy.fromJson(Map<String, dynamic>.from(e)))
                .toList();
            _advGridLocalLockUntil.clear();
          }
          final ackNa = decoded['night_auction'];
          if (ackNa is Map) {
            _applyCloudNightAuction(NightAuctionState.fromJson(Map<String, dynamic>.from(ackNa)));
          }
          _mergeCloudIntoSnapshot();
          notifyListeners();
          if (ackRev > 0) return;
        }
      } catch (_) {}
      if (_advGridParamTimers.isEmpty) {
        await _pollHttpHubOnce();
      }
    } catch (e) {
      tqStatusMessage = '云端指令发送异常: $e';
      notifyListeners();
    } finally {
      _hubCmdInFlight = max(0, _hubCmdInFlight - 1);
      client.close();
    }
  }

  Future<void> connectTqGateway(
    String url, {
    String? username,
    String? password,
  }) async {
    await disconnectTqGateway();
    try {
      final channel = WebSocketChannel.connect(Uri.parse(url));
      _wsChannel = channel;
      _hasReceivedTqSnapshot = false;
      tqGatewayUrl = url;
      tqStatusMessage = '正在连接天勤网关...';
      notifyListeners();

      if (username != null &&
          username.trim().isNotEmpty &&
          password != null &&
          password.trim().isNotEmpty) {
        channel.sink.add(jsonEncode({
          'action': 'login',
          'username': username.trim(),
          'password': password.trim(),
          'symbols': snapshot.instruments.map((i) => i.symbol).toList(),
        }));
      }

      _wsSub = channel.stream.listen(
        (raw) {
          final msg = jsonDecode(raw as String) as Map<String, dynamic>;
          if (msg['type'] == 'snapshot' && msg['data'] != null) {
            snapshot =
                EngineSnapshot.fromJson(msg['data'] as Map<String, dynamic>);
            _hasReceivedTqSnapshot = true;
            if (snapshot.advancedGrids.isNotEmpty) {
              cloudStrategies = _mergeIncomingCloudStrategies(snapshot.advancedGrids);
            }
            if (snapshot.nightAuction != null) {
              _applyCloudNightAuction(snapshot.nightAuction!);
            }
            _cloudAccountMode = snapshot.accountMode;
            _cloudBrokerLabel = snapshot.brokerLabel;
            _cloudHasLiveConfig = snapshot.hasLiveConfig;
            _cloudHasKqConfig = snapshot.hasKqConfig;
            if (!snapshot.quotes.any((q) => q.symbol == selectedSymbol) &&
                snapshot.quotes.isNotEmpty) {
              selectedSymbol = snapshot.quotes.first.symbol;
            }
            tqStatusMessage = null;
            notifyListeners();
          } else if (msg['type'] == 'need_login') {
            tqStatusMessage = msg['message'] as String? ?? '请输入天勤账号密码登录';
            notifyListeners();
          } else if (msg['type'] == 'status') {
            tqStatusMessage = msg['message'] as String?;
            notifyListeners();
          } else if (msg['type'] == 'error') {
            tqStatusMessage = msg['error'] as String?;
            notifyListeners();
          }
        },
        onError: (e) {
          tqStatusMessage = '天勤网关连接失败: $e';
          disconnectTqGateway();
        },
        onDone: () {
          if (_wsChannel != null) {
            tqStatusMessage = '天勤网关连接已断开';
            disconnectTqGateway();
          }
        },
      );
    } catch (e) {
      tqStatusMessage = '无效地址或连接失败: $e';
      notifyListeners();
    }
  }

  Future<void> disconnectTqGateway() async {
    _httpHubTimer?.cancel();
    _httpHubTimer = null;
    _isHttpHubConnected = false;
    cloudStrategies = [];
    cloudNightAuction = null;
    _pushedLocalAuctionOnce = false;
    _cloudAccount = null;
    _cloudPositions = [];
    _cloudOrders = [];
    _cloudTrades = [];
    _cloudInstruments = null;
    _cloudQuotes = null;
    _cloudKlines = null;
    _cloudAccountMode = null;
    _cloudBrokerLabel = null;
    _cloudHasLiveConfig = false;
    _cloudHasKqConfig = false;
    _switchingAccount = false;
    _cloudStateRev = 0;
    _hubCmdInFlight = 0;
    _advGridLocalLockUntil.clear();
    _advGridDeletedUntil.clear();
    for (final t in _advGridParamTimers.values) {
      t.cancel();
    }
    _advGridParamTimers.clear();
    await _wsSub?.cancel();
    _wsSub = null;
    await _wsChannel?.sink.close();
    _wsChannel = null;
    _hasReceivedTqSnapshot = false;
    snapshot = _localBackend.getSnapshot();
    if (!snapshot.quotes.any((q) => q.symbol == selectedSymbol) &&
        snapshot.quotes.isNotEmpty) {
      selectedSymbol = snapshot.quotes.first.symbol;
    }
    notifyListeners();
  }

  Future<String?> switchAccountMode(String targetMode) async {
    if (!isTqConnected) {
      return '请先点亮右上角「交易上云」连接网关';
    }
    if (_switchingAccount) return null;
    _switchingAccount = true;
    notifyListeners();
    try {
      if (_isHttpHubConnected && tqGatewayUrl != null) {
        final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
        try {
          final uri = _buildHubUri(tqGatewayUrl!, '/hubcmd');
          final req = await client.postUrl(uri);
          final bytes = utf8.encode(jsonEncode({
            'target': 0,
            'path': '/switch_account',
            'body': jsonEncode({'mode': targetMode}),
          }));
          req.headers.set('Content-Type', 'application/json; charset=utf-8');
          req.contentLength = bytes.length;
          req.add(bytes);
          final resp = await req.close();
          final raw = await resp.transform(utf8.decoder).join();
          final decoded = jsonDecode(raw) as Map<String, dynamic>;
          if (decoded['ok'] != true) {
            return (decoded['error'] as String?) ?? '切换账户失败';
          }
          _cloudAccountMode = (decoded['account_mode'] as String?) ?? targetMode;
          if (decoded['broker_label'] is String) {
            _cloudBrokerLabel = decoded['broker_label'] as String;
          }
          await Future.delayed(const Duration(milliseconds: 350));
          await _pollHttpHubOnce();
          return null;
        } finally {
          client.close();
        }
      }
      if (_wsChannel != null && _hasReceivedTqSnapshot) {
        _sendWs({'action': 'switch_account', 'mode': targetMode});
        return null;
      }
      return '未检测到可用的云端网关连接';
    } catch (e) {
      return '切换账户异常: $e';
    } finally {
      _switchingAccount = false;
      notifyListeners();
    }
  }

  void _sendWs(Map<String, dynamic> payload) {
    _wsChannel?.sink.add(jsonEncode(payload));
  }

  Instrument get currentInstrument => snapshot.instruments.firstWhere(
        (i) => i.symbol == selectedSymbol,
        orElse: () => snapshot.instruments.first,
      );

  QuoteTick get currentQuote => snapshot.quotes.firstWhere(
        (q) => q.symbol == selectedSymbol,
        orElse: () => snapshot.quotes.first,
      );

  List<KlineBar> get currentKlines => snapshot.klines[selectedSymbol] ?? const [];

  List<GridStrategy> get currentSymbolGrids =>
      snapshot.grids.where((g) => g.symbol == selectedSymbol).toList();

  bool _syncingLive = false;
  int _auctionPollTick = 0;

  void _startTimer() {
    _timer?.cancel();
    // Kick off immediate real-time quote fetch on startup
    _pollTick();
    _timer = Timer.periodic(const Duration(milliseconds: 1200), (_) {
      if (!isRunning) return;
      if (_wsChannel != null && _hasReceivedTqSnapshot) return;
      _pollTick();
    });
  }

  Future<void> _pollTick() async {
    if (_syncingLive || _appInBackground) return;
    // 开启交易上云后冻结本地模拟撮合，避免后台跑模拟与云端界面来回闪烁
    if (cloudDesired || _isHttpHubConnected) {
      if (_isHttpHubConnected) {
        _mergeCloudIntoSnapshot();
        notifyListeners();
      }
      return;
    }
    _syncingLive = true;
    try {
      var gotLive = false;
      if (_localBackend is LocalDartFallbackBackend) {
        gotLive = await (_localBackend as LocalDartFallbackBackend)
            .syncLiveQuotesFromPublicApi();
      }
      if (_isHttpHubConnected) {
        _mergeCloudIntoSnapshot();
      } else if (gotLive) {
        snapshot = _localBackend.getSnapshot();
        _evaluateAdvancedGrids();
      } else {
        snapshot = _localBackend.stepTick();
        _evaluateAdvancedGrids();
      }
      notifyListeners();
    } finally {
      _syncingLive = false;
    }
  }

  /// Auto-gear table from LongP2705_pure.py:
  /// Long:  0%->7/6, 20%->7/7, 40%->6/7, 60%->5/7, 80%->5/8
  /// Short: 0%->6/7, 20%->7/7, 40%->7/6, 60%->7/5, 80%->8/5
  (int, int) _resolveGear(AdvancedGridStrategy g, int heldLots) {
    final bs = max(1, g.sellGap);
    final bb = max(1, g.buyGap);
    if (!g.gearEnable) return (bs, bb);
    final ratio = g.planLots > 0 ? heldLots / g.planLots : 0.0;
    if (g.direction == 'Long') {
      if (ratio >= 0.80) return (max(1, bs - 2), bb + 2);
      if (ratio >= 0.60) return (max(1, bs - 2), bb + 1);
      if (ratio >= 0.40) return (max(1, bs - 1), bb + 1);
      if (ratio >= 0.20) return (bs, bb + 1);
      return (bs, bb);
    } else {
      if (ratio >= 0.80) return (bs + 2, max(1, bb - 2));
      if (ratio >= 0.60) return (bs + 1, max(1, bb - 2));
      if (ratio >= 0.40) return (bs + 1, max(1, bb - 1));
      if (ratio >= 0.20) return (bs + 1, bb);
      return (bs, bb);
    }
  }

  /// Step-widen table from LongP2705_pure.py (+1..+5 ticks at 50%..90% filled)
  int _resolveStepTicks(AdvancedGridStrategy g, int heldLots) {
    if (!g.stepWidenEnable || g.planLots <= 0) return g.gridStepPoints;
    final ratio = heldLots / g.planLots;
    var extra = 0;
    if (ratio >= 0.90) {
      extra = 5;
    } else if (ratio >= 0.80) {
      extra = 4;
    } else if (ratio >= 0.70) {
      extra = 3;
    } else if (ratio >= 0.60) {
      extra = 2;
    } else if (ratio >= 0.50) {
      extra = 1;
    }
    return g.gridStepPoints + extra;
  }

  double _roundToTick(double px, double tick) =>
      tick <= 0 ? px : ((px / tick).round() * tick * 1e6).round() / 1e6;

  String? createAdvancedGrid({
    required String name,
    required String direction,
    required int planLots,
    required int lotsPerOrder,
    required int gridStepPoints,
    required int sellGap,
    required int buyGap,
    required bool gearEnable,
    required bool stepWidenEnable,
    double? pxFloor,
    double? pxCeil,
  }) {
    if (planLots < 1 || lotsPerOrder < 1 || gridStepPoints < 1) {
      return '计划手数、每笔手数与步长必须大于 0';
    }
    if (pxFloor != null && pxCeil != null && pxFloor >= pxCeil) {
      return '价格下限必须小于价格上限';
    }
    final inst = currentInstrument;
    final quote = currentQuote;
    final isLong = direction == 'Long';
    final (sGap, bGap) = gearEnable
        ? (isLong ? (7, 6) : (6, 7))
        : (sellGap, buyGap);
    final stepPts = max(
      inst.tickSize,
      _roundToTick(gridStepPoints.toDouble(), inst.tickSize),
    );
    final initOpenPx = _roundToTick(
      isLong
          ? quote.lastPrice - stepPts
          : quote.lastPrice + stepPts,
      inst.tickSize,
    );
    final created = AdvancedGridStrategy(
      id: 'ADV${(_advGridSeq++).toString().padLeft(3, '0')}',
      symbol: selectedSymbol,
      name: name.isEmpty ? '$selectedSymbol 动态网格' : name,
      direction: direction,
      planLots: planLots,
      lotsPerOrder: lotsPerOrder,
      gridStepPoints: gridStepPoints,
      sellGap: sellGap,
      buyGap: buyGap,
      gearEnable: gearEnable,
      stepWidenEnable: stepWidenEnable,
      pxFloor: pxFloor,
      pxCeil: pxCeil,
      active: true,
      nextOpenPrice: initOpenPx,
      activeSellGap: sGap,
      activeBuyGap: bGap,
      effectiveStepTicks: gridStepPoints,
      entries: const [],
      pairCount: 0,
      realizedPoints: 0.0,
      lastEvent: '已启动 · 下一开仓价 ${initOpenPx.toStringAsFixed(1)} · 档位 $sGap/$bGap',
    );
    if (_isHttpHubConnected) {
      final payload = created.toJson()..remove('id');
      cloudStrategies.insert(0, created);
      notifyListeners();
      _postHubCmd('/adv_create', jsonEncode(payload));
      return null;
    }
    if (_wsChannel != null && _hasReceivedTqSnapshot) {
      final payload = created.toJson()..remove('id');
      cloudStrategies.insert(0, created);
      notifyListeners();
      _sendWs({'action': 'create_adv_grid', 'strategy': payload});
      return null;
    }
    advancedGrids.insert(0, created);
    notifyListeners();
    return null;
  }

  void adjustAdvancedGridPlan(String id, int delta) {
    if (_isHttpHubConnected) {
      final cIdx = cloudStrategies.indexWhere((g) => g.id == id);
      if (cIdx >= 0) {
        final g = cloudStrategies[cIdx];
        final nextPlan = max(0, g.planLots + delta);
        cloudStrategies[cIdx] = g.copyWith(
          planLots: nextPlan,
          lastEvent: '同步计划手数 → $nextPlan 手...',
        );
        _lockAdvGridLocal(id);
        notifyListeners();
      }
      if (id.startsWith('CLOUD_')) {
        final port = int.tryParse(id.replaceFirst('CLOUD_', '')) ?? 0;
        final path = delta >= 0 ? '/planup' : '/plandown';
        _postDirectPeerCmd(port, path, '${delta.abs()}');
      } else {
        _postHubCmd(delta >= 0 ? '/planup' : '/plandown', '${delta.abs()}', strategyId: id);
      }
      return;
    }
    if (_wsChannel != null && _hasReceivedTqSnapshot) {
      final cIdx = cloudStrategies.indexWhere((g) => g.id == id);
      if (cIdx >= 0) {
        final g = cloudStrategies[cIdx];
        cloudStrategies[cIdx] = g.copyWith(planLots: max(0, g.planLots + delta));
        notifyListeners();
      }
      _sendWs({'action': 'adjust_adv_grid_plan', 'id': id, 'delta': delta});
      return;
    }
    final idx = advancedGrids.indexWhere((g) => g.id == id);
    if (idx < 0) return;
    final g = advancedGrids[idx];
    final nextPlan = max(0, g.planLots + delta);
    final (sGap, bGap) = _resolveGear(g.copyWith(planLots: nextPlan), g.heldLots);
    final effStep = _resolveStepTicks(g.copyWith(planLots: nextPlan), g.heldLots);
    advancedGrids[idx] = g.copyWith(
      planLots: nextPlan,
      activeSellGap: sGap,
      activeBuyGap: bGap,
      effectiveStepTicks: effStep,
      lastEvent: '计划持仓调整 ${delta >= 0 ? '+$delta' : '$delta'} → $nextPlan 手',
    );
    notifyListeners();
  }

  void toggleAdvancedGrid(String id, {bool? active}) {
    if (_isHttpHubConnected) {
      final cIdx = cloudStrategies.indexWhere((g) => g.id == id);
      final targetActive = active ?? (cIdx >= 0 ? !cloudStrategies[cIdx].active : null);
      if (cIdx >= 0 && targetActive != null) {
        final g = cloudStrategies[cIdx];
        cloudStrategies[cIdx] = g.copyWith(
          active: targetActive,
          lastEvent: targetActive ? '同步启动策略...' : '同步暂停策略...',
        );
        _lockAdvGridLocal(id);
        notifyListeners();
      }
      _postHubCmd(
        '/toggle',
        jsonEncode({'id': id, if (targetActive != null) 'active': targetActive}),
        strategyId: id,
      );
      return;
    }
    if (_wsChannel != null && _hasReceivedTqSnapshot) {
      final cIdx = cloudStrategies.indexWhere((g) => g.id == id);
      final targetActive = active ?? (cIdx >= 0 ? !cloudStrategies[cIdx].active : null);
      if (cIdx >= 0 && targetActive != null) {
        final g = cloudStrategies[cIdx];
        cloudStrategies[cIdx] = g.copyWith(active: targetActive);
        notifyListeners();
      }
      _sendWs({'action': 'toggle_adv_grid', 'id': id, if (targetActive != null) 'active': targetActive});
      return;
    }
    final idx = advancedGrids.indexWhere((g) => g.id == id);
    if (idx < 0) return;
    final g = advancedGrids[idx];
    final targetActive = active ?? !g.active;
    advancedGrids[idx] = g.copyWith(
      active: targetActive,
      lastEvent: targetActive ? '手动恢复运行' : '手动暂停',
    );
    notifyListeners();
  }

  void deleteAdvancedGrid(String id) {
    if (_isHttpHubConnected) {
      _advGridParamTimers.remove(id)?.cancel();
      _advGridLocalLockUntil.remove(id);
      _advGridDeletedUntil[id] = DateTime.now().add(const Duration(seconds: 4));
      cloudStrategies.removeWhere((g) => g.id == id);
      notifyListeners();
      _postHubCmd('/adv_delete', jsonEncode({'id': id}), strategyId: id);
      return;
    }
    if (_wsChannel != null && _hasReceivedTqSnapshot) {
      cloudStrategies.removeWhere((g) => g.id == id);
      notifyListeners();
      _sendWs({'action': 'delete_adv_grid', 'id': id});
      return;
    }
    advancedGrids.removeWhere((g) => g.id == id);
    notifyListeners();
  }

  int _countEntriesAtPrice(List<AdvancedGridEntry> list, double px, double tick) =>
      list.where((e) => (e.entryPrice - px).abs() < tick * 0.4).length;

  double _nextEmptyOpenPrice(
    double candidate,
    bool isLong,
    double stepPts,
    double tick,
    List<AdvancedGridEntry> occupied,
  ) {
    final base = _roundToTick(candidate, tick);
    final step = max(tick, _roundToTick(stepPts, tick));
    // 1. 优先向前跳最多 3 格找完全空价位 (count == 0)
    var px = base;
    for (var k = 0; k <= 3; k++) {
      if (_countEntriesAtPrice(occupied, px, tick) == 0) return px;
      px = _roundToTick(isLong ? px - step : px + step, tick);
    }
    // 2. 前 3 格均有单时：回退到基准位，按硬上限 <= 2 笔找空位（禁止单价堆超 2 笔）
    px = base;
    for (var k = 0; k < 50; k++) {
      if (_countEntriesAtPrice(occupied, px, tick) < 2) return px;
      px = _roundToTick(isLong ? px - step : px + step, tick);
    }
    return px;
  }

  double _nextEmptyClosePrice(
    double candidate,
    bool isLong,
    double tick,
    List<AdvancedGridEntry> occupied,
  ) {
    var px = _roundToTick(candidate, tick);
    // 止盈优先同价合并排队（最多 3 笔），超过 3 笔才向外推 1 tick
    for (var k = 0; k < 20; k++) {
      final count = occupied.where((e) => (e.targetClosePrice - px).abs() < tick * 0.4).length;
      if (count < 3) return px;
      px = _roundToTick(isLong ? px + tick : px - tick, tick);
    }
    return px;
  }

  bool _isInTradingSession(String symbol, DateTime dt) {
    final hm = dt.hour * 100 + dt.minute;
    // 提前 1 分钟截止（10:14 / 11:29 / 14:59 / 22:59，贵金属夜盘 02:29），留足撤单窗口
    final isDay = (hm >= 900 && hm < 1014) ||
        (hm >= 1030 && hm < 1129) ||
        (hm >= 1330 && hm < 1459);
    final isMetal = symbol.contains('ag') || symbol.contains('au');
    final isNight = isMetal
        ? (hm >= 2100 || hm < 229)
        : (hm >= 2100 && hm < 2259);
    return isDay || isNight;
  }

  void _evaluateAdvancedGrids() {
    final nowDt = DateTime.now();
    final nowMs = nowDt.millisecondsSinceEpoch;
    for (var i = 0; i < advancedGrids.length; i++) {
      var g = advancedGrids[i];
      if (!g.active) continue;
      if (g.autoSessionEnable && isTqConnected && !_isInTradingSession(g.symbol, nowDt)) {
        final workingOrders = snapshot.orders
            .where((o) => o.symbol == g.symbol && o.status == 'Working')
            .toList();
        for (final o in workingOrders) {
          cancelOrder(o.id);
        }
        if (g.lastFillMs != nowMs || workingOrders.isNotEmpty) {
          advancedGrids[i] = g.copyWith(
            lastFillMs: nowMs,
            lastEvent: '[提前1分撤单] 收盘前1分钟自动撤单待机，开盘后恢复',
          );
        }
        continue;
      }
      final qMatches = snapshot.quotes.where((q) => q.symbol == g.symbol);
      final iMatches = snapshot.instruments.where((e) => e.symbol == g.symbol);
      if (qMatches.isEmpty || iMatches.isEmpty) continue;
      final quote = qMatches.first;
      final inst = iMatches.first;

      final lastP = quote.lastPrice;
      final tick = inst.tickSize;
      final isLong = g.direction == 'Long';
      final entries = List<AdvancedGridEntry>.from(g.entries);
      var pairCount = g.pairCount;
      var realizedPts = g.realizedPoints;
      var nextOpenPx = g.nextOpenPrice;
      var rollAccPts = g.rollAccPts;
      var rollNeedPts = g.rollNeedPts;
      var rollSide = g.rollSide;
      var rollCount = g.rollCount;
      var rearrangeCount = g.rearrangeCount;
      var lastFillMs = g.lastFillMs == 0 ? nowMs : g.lastFillMs;
      var lastRearrangeMs = g.lastRearrangeMs;
      var lastEvent = g.lastEvent;

      // 1. Check take-profit closes first (never blocked by pxFloor/pxCeil)
      final remaining = <AdvancedGridEntry>[];
      var closedAny = false;
      for (final entry in entries) {
        final hitClose = isLong
            ? lastP >= entry.targetClosePrice
            : lastP <= entry.targetClosePrice;
        if (hitClose) {
          final pts = isLong
              ? (lastP - entry.entryPrice) * entry.volume
              : (entry.entryPrice - lastP) * entry.volume;
          pairCount += 1;
          realizedPts += pts;
          if (pts > 0) rollAccPts += pts; // 盈利累加进移单池
          lastFillMs = nowMs;
          closedAny = true;
          _localBackend.placeOrder(
            symbol: g.symbol,
            side: isLong ? 'Sell' : 'Buy',
            offset: 'Close',
            priceMode: 'Counterparty',
            volume: entry.volume,
          );
          final heldRem = remaining.fold<int>(0, (s, e) => s + e.volume);
          final (sGapNow, bGapNow) = _resolveGear(g, heldRem);
          final refillGap = isLong ? bGapNow : sGapNow;
          final rawRefill = _roundToTick(
            isLong ? lastP - refillGap * tick : lastP + refillGap * tick,
            tick,
          );
          final refillStep = max(tick, _roundToTick(g.gridStepPoints.toDouble(), tick));
          nextOpenPx = _nextEmptyOpenPrice(rawRefill, isLong, refillStep, tick, remaining);
          lastEvent = '平仓套利 @ ${lastP.toStringAsFixed(1)} (+${pts.toStringAsFixed(1)}点) · 回补 ${nextOpenPx.toStringAsFixed(1)}';
        } else {
          remaining.add(entry);
        }
      }

      // 2. Check new ladder open (guarded by planLots & pxFloor/pxCeil)
      var held = remaining.fold<int>(0, (s, e) => s + e.volume);
      final (sGap, bGap) = _resolveGear(g, held);
      final inBand = (g.pxFloor == null || lastP >= g.pxFloor!) &&
          (g.pxCeil == null || lastP <= g.pxCeil!);

      if (inBand && held + g.lotsPerOrder <= g.planLots) {
        final basePts = max(tick, _roundToTick(g.gridStepPoints.toDouble(), tick));
        final extraTicks = _resolveStepTicks(g, held) - g.gridStepPoints;
        final nextStepPts = _roundToTick(basePts + extraTicks * tick, tick);
        // 堆叠重排：优先跳3格找空位，硬上限每价位最多2笔
        if (_countEntriesAtPrice(remaining, nextOpenPx, tick) >= 2) {
          nextOpenPx = _nextEmptyOpenPrice(nextOpenPx, isLong, nextStepPts, tick, remaining);
        }
        final hitOpen = isLong ? lastP <= nextOpenPx : lastP >= nextOpenPx;
        if (hitOpen && _countEntriesAtPrice(remaining, lastP, tick) < 2) {
          final closeGap = isLong ? sGap : bGap;
          final rawClose = _roundToTick(
            isLong ? lastP + closeGap * tick : lastP - closeGap * tick,
            tick,
          );
          final targetClose = _nextEmptyClosePrice(rawClose, isLong, tick, remaining);
          remaining.add(
            AdvancedGridEntry(
              id: _advEntrySeq++,
              entryPrice: lastP,
              targetClosePrice: targetClose,
              volume: g.lotsPerOrder,
            ),
          );
          lastFillMs = nowMs;
          _localBackend.placeOrder(
            symbol: g.symbol,
            side: isLong ? 'Buy' : 'Sell',
            offset: 'Open',
            priceMode: 'Counterparty',
            volume: g.lotsPerOrder,
          );
          held += g.lotsPerOrder;
          final afterExtra = _resolveStepTicks(g, held) - g.gridStepPoints;
          final afterStepPts = _roundToTick(basePts + afterExtra * tick, tick);
          nextOpenPx = _nextEmptyOpenPrice(
            isLong ? lastP - afterStepPts : lastP + afterStepPts,
            isLong,
            afterStepPts,
            tick,
            remaining,
          );
          lastEvent = '${isLong ? '买开' : '卖开'} ${g.lotsPerOrder}手 @ ${lastP.toStringAsFixed(1)} → 挂平 ${targetClose.toStringAsFixed(1)}';
        }
      }

      // 3. 满套/低仓滚动移单（与 LongP2705_pure.py _check_roll 一致：10/15% 低仓、90/85% 满仓）
      final occ = g.planLots > 0 ? held / g.planLots : 0.0;
      if (g.rollEnable && g.planLots > 0) {
        if (rollSide == 'low' && (held <= 0 || occ >= 0.15)) {
          rollSide = '';
          if (rollAccPts > 0) rollAccPts = 0.0; // 只清正数，保留负数亏欠
        } else if (rollSide == 'high' && occ <= 0.85) {
          rollSide = '';
          if (rollAccPts > 0) rollAccPts = 0.0;
        }
        if (rollSide.isEmpty) {
          if (held > 0 && occ < 0.10) {
            rollSide = 'low';
          } else if (occ >= 0.90) {
            rollSide = 'high';
          }
        }
        if (rollSide.isEmpty) {
          rollNeedPts = 0.0;
        } else if (rollSide == 'high') {
          // 挑最浅套牢单（仍在水中且离现价最近）
          int? shallowIdx;
          double shallowDist = double.infinity;
          for (var ei = 0; ei < remaining.length; ei++) {
            final e = remaining[ei];
            final dist = isLong ? (e.entryPrice - lastP) : (lastP - e.entryPrice);
            if (dist > 0 && dist < shallowDist) {
              shallowDist = dist;
              shallowIdx = ei;
            }
          }
          if (shallowIdx != null) {
            final cand = remaining[shallowIdx];
            // 盈利池门槛 = 本笔套牢点数 × 手数 × 盈利池比例(0~100%)；0% 时不用盈利直接搬
            final pctFactor = g.rollPoolPct.clamp(0, 100) / 100.0;
            rollNeedPts = shallowDist * cand.volume * pctFactor;
            if (rollAccPts >= rollNeedPts) {
              final closeGap = isLong ? sGap : bGap;
              final newTarget = _roundToTick(
                isLong ? lastP + closeGap * tick : lastP - closeGap * tick,
                tick,
              );
              final priceImproves = isLong
                  ? newTarget < cand.targetClosePrice
                  : newTarget > cand.targetClosePrice;
              if (priceImproves) {
                remaining[shallowIdx] = AdvancedGridEntry(
                  id: cand.id,
                  entryPrice: cand.entryPrice,
                  targetClosePrice: newTarget,
                  volume: cand.volume,
                );
                if (rollNeedPts > 0) rollAccPts = 0.0;
                rollCount += 1;
                lastEvent = '[滚动移单] 满仓搬最浅套单 ${cand.targetClosePrice.toStringAsFixed(1)}→${newTarget.toStringAsFixed(1)} (门槛${g.rollPoolPct}%)';
              }
            }
          } else {
            rollNeedPts = 0.0;
          }
        } else if (rollSide == 'low') {
          final giveUp = (lastP - nextOpenPx).abs();
          final pctFactor = g.rollPoolPct.clamp(0, 100) / 100.0;
          rollNeedPts = giveUp * g.lotsPerOrder * pctFactor;
          if (rollAccPts >= rollNeedPts && giveUp >= tick) {
            nextOpenPx = _roundToTick(lastP, tick);
            if (rollNeedPts > 0) rollAccPts = 0.0;
            rollCount += 1;
            lastEvent = '[滚动移单] 低仓拉远单至盘口 ${nextOpenPx.toStringAsFixed(1)} (门槛${g.rollPoolPct}%)';
          }
        }
      } else {
        rollSide = '';
        rollNeedPts = 0.0;
      }

      // 4. 真空重排（任何未满仓位段只要 60秒无成交 + 上下8tick真空，就把远端开仓单拉至对手价成交，保证不断链；绝不割肉平套单）
      if (g.rearrangeEnable && g.planLots > 0 && inBand && held + g.lotsPerOrder <= g.planLots) {
        final noFillElapsedSec = (nowMs - lastFillMs) / 1000.0;
        final cooldownElapsedSec = (nowMs - lastRearrangeMs) / 1000.0;
        final vacuumDist = 8.0 * tick;
        final hasNearClose = remaining.any((e) => (e.targetClosePrice - lastP).abs() <= vacuumDist);
        if (!hasNearClose &&
            (nextOpenPx - lastP).abs() > vacuumDist &&
            noFillElapsedSec >= g.noFillRearrangeSec &&
            cooldownElapsedSec >= 60.0) {
          final ask1 = quote.asks.isNotEmpty ? quote.asks.first.price : lastP;
          final bid1 = quote.bids.isNotEmpty ? quote.bids.first.price : lastP;
          final targetOpen = _roundToTick(isLong ? ask1 : bid1, tick);
          final pullsTowardMarket = isLong ? targetOpen > nextOpenPx : targetOpen < nextOpenPx;
          if (pullsTowardMarket) {
            nextOpenPx = targetOpen;
            lastRearrangeMs = nowMs;
            rearrangeCount += 1;
            lastEvent = '[真空重排] 持仓${(occ * 100).round()}%且60s真空，拉远单至对手价 ${nextOpenPx.toStringAsFixed(1)} 接链';
          }
        }
      }

      if (closedAny || remaining.length != g.entries.length) {
        snapshot = _localBackend.getSnapshot();
      }
      final finalHeld = remaining.fold<int>(0, (s, e) => s + e.volume);
      final (finalSGap, finalBGap) = _resolveGear(g, finalHeld);
      final finalStep = _resolveStepTicks(g, finalHeld);

      advancedGrids[i] = g.copyWith(
        nextOpenPrice: nextOpenPx,
        activeSellGap: finalSGap,
        activeBuyGap: finalBGap,
        effectiveStepTicks: finalStep,
        entries: remaining,
        pairCount: pairCount,
        realizedPoints: realizedPts,
        rollAccPts: rollAccPts,
        rollNeedPts: rollNeedPts,
        rollSide: rollSide,
        rollCount: rollCount,
        rearrangeCount: rearrangeCount,
        lastFillMs: lastFillMs,
        lastRearrangeMs: lastRearrangeMs,
        lastEvent: lastEvent,
      );
    }
  }

  void toggleFeed() {
    isRunning = !isRunning;
    notifyListeners();
  }

  void selectSymbol(String symbol) {
    selectedSymbol = symbol;
    selectedLimitPrice = null;
    notifyListeners();
  }

  String? addContract({
    required String symbol,
    required String name,
    required double tickSize,
    required double basePrice,
  }) {
    final sym = symbol.trim();
    if (sym.isEmpty) return '合约代码不能为空';
    if (snapshot.instruments.any((i) => i.symbol == sym)) return '该合约已在列表中';
    final inst = Instrument(
      symbol: sym,
      name: name.trim().isEmpty ? sym : name.trim(),
      exchange: sym.contains('.') ? sym.split('.').first : 'FUT',
      tickSize: tickSize > 0 ? tickSize : 1.0,
      multiplier: 10.0,
      marginRate: 0.10,
      commissionPerLot: 5.0,
    );
    if (_localBackend is LocalDartFallbackBackend) {
      (_localBackend as LocalDartFallbackBackend).addInstrument(inst, basePrice);
    }
    snapshot = _localBackend.getSnapshot();
    selectedSymbol = sym;
    notifyListeners();
    _pollTick();
    return null;
  }

  String? removeContract(String symbol) {
    if (snapshot.instruments.length <= 1) return '至少保留 1 个合约';
    if (_localBackend is LocalDartFallbackBackend) {
      (_localBackend as LocalDartFallbackBackend).removeInstrument(symbol);
    }
    snapshot = _localBackend.getSnapshot();
    if (selectedSymbol == symbol && snapshot.instruments.isNotEmpty) {
      selectedSymbol = snapshot.instruments.first.symbol;
    }
    notifyListeners();
    return null;
  }

  void pickLimitPrice(double price) {
    selectedLimitPrice = price;
    notifyListeners();
  }

  String? submitOrder({
    required String side,
    required String offset,
    required String priceMode,
    double? limitPrice,
    required int volume,
  }) {
    if (_isHttpHubConnected) {
      final q = currentQuote;
      final px = priceMode == 'Limit' && limitPrice != null
          ? limitPrice
          : (side == 'Buy'
              ? (q.asks.isNotEmpty ? q.asks.first.price : q.lastPrice)
              : (q.bids.isNotEmpty ? q.bids.first.price : q.lastPrice));
      final ask1 = q.asks.isNotEmpty ? q.asks.first.price : q.lastPrice;
      final bid1 = q.bids.isNotEmpty ? q.bids.first.price : q.lastPrice;
      final rests = priceMode == 'Limit' &&
          ((side == 'Buy' && px < ask1) || (side == 'Sell' && px > bid1));
      if (rests) {
        _cloudOrders.insert(
          0,
          OrderRecord(
            id: 'OPT_${DateTime.now().millisecondsSinceEpoch}',
            symbol: selectedSymbol,
            side: side,
            offset: offset,
            priceMode: 'Limit',
            price: px,
            volume: volume,
            filledVolume: 0,
            filledPrice: 0,
            status: 'Working',
            source: 'cloud',
            message: '报单中',
          ),
        );
        _mergeCloudIntoSnapshot();
        notifyListeners();
      }
      _postHubCmd(
        '/trade',
        jsonEncode({
          'symbol': selectedSymbol,
          'side': side.toLowerCase(),
          'offset': offset.toLowerCase(),
          'price_mode': priceMode,
          'price': px,
          'vol': volume,
        }),
        symbol: selectedSymbol,
      );
      return null;
    }
    if (isTqConnected) {
      _sendWs({
        'action': 'place_order',
        'symbol': selectedSymbol,
        'side': side,
        'offset': offset,
        'price_mode': priceMode,
        'limit_price': limitPrice,
        'volume': volume,
      });
      return null;
    }
    final err = _localBackend.placeOrder(
      symbol: selectedSymbol,
      side: side,
      offset: offset,
      priceMode: priceMode,
      limitPrice: limitPrice,
      volume: volume,
    );
    snapshot = _localBackend.getSnapshot();
    notifyListeners();
    return err;
  }

  String? cancelOrder(String id) {
    if (_isHttpHubConnected) {
      _postHubCmd('/cancel_order', jsonEncode({'order_id': id}));
      return null;
    }
    if (isTqConnected) {
      _sendWs({'action': 'cancel_order', 'order_id': id});
      return null;
    }
    final err = _localBackend.cancelOrder(id);
    snapshot = _localBackend.getSnapshot();
    notifyListeners();
    return err;
  }

  String? reversePosition(String symbol, bool isLong) {
    if (_isHttpHubConnected) {
      _postHubCmd('/reverse', jsonEncode({'symbol': symbol, 'is_long': isLong}), symbol: symbol);
      return null;
    }
    if (isTqConnected) {
      _sendWs({'action': 'reverse_position', 'symbol': symbol, 'is_long': isLong});
      return null;
    }
    final err = _localBackend.reversePosition(symbol, isLong);
    snapshot = _localBackend.getSnapshot();
    notifyListeners();
    return err;
  }

  void closeAll({String? symbol}) {
    if (_isHttpHubConnected) {
      _postHubCmd('/close_all', jsonEncode({'symbol': symbol ?? ''}), symbol: symbol);
      return;
    }
    if (isTqConnected) {
      _sendWs({'action': 'close_all', 'symbol': symbol ?? ''});
      return;
    }
    _localBackend.closeAll(symbol);
    snapshot = _localBackend.getSnapshot();
    notifyListeners();
  }

  String? createGrid({
    required String name,
    required double lowerPrice,
    required double upperPrice,
    required int gridCount,
    required int lotPerGrid,
    required String mode,
    required String spacing,
    double? stopLossPrice,
    double? takeProfitPrice,
  }) {
    if (isTqConnected) {
      _sendWs({
        'action': 'create_grid',
        'symbol': selectedSymbol,
        'name': name,
        'lower_price': lowerPrice,
        'upper_price': upperPrice,
        'grid_count': gridCount,
        'lot_per_grid': lotPerGrid,
        'mode': mode,
        'spacing': spacing,
        'stop_loss_price': stopLossPrice,
        'take_profit_price': takeProfitPrice,
      });
      return null;
    }
    final err = _localBackend.createGrid(
      symbol: selectedSymbol,
      name: name,
      lowerPrice: lowerPrice,
      upperPrice: upperPrice,
      gridCount: gridCount,
      lotPerGrid: lotPerGrid,
      mode: mode,
      spacing: spacing,
      stopLossPrice: stopLossPrice,
      takeProfitPrice: takeProfitPrice,
    );
    snapshot = _localBackend.getSnapshot();
    notifyListeners();
    return err;
  }

  void toggleGrid(String id) {
    if (isTqConnected) {
      _sendWs({'action': 'toggle_grid', 'grid_id': id});
      return;
    }
    _localBackend.toggleGrid(id);
    snapshot = _localBackend.getSnapshot();
    notifyListeners();
  }

  void deleteGrid(String id) {
    if (isTqConnected) {
      _sendWs({'action': 'delete_grid', 'grid_id': id});
      return;
    }
    _localBackend.deleteGrid(id);
    snapshot = _localBackend.getSnapshot();
    notifyListeners();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _httpHubTimer?.cancel();
    _wsSub?.cancel();
    _wsChannel?.sink.close();
    _localBackend.dispose();
    super.dispose();
  }
}
