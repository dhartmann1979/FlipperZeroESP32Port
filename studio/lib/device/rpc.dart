// Flipper-Protobuf-RPC: jede Nachricht ist ein PB.Main mit vorangestellter Länge (Varint). Antworten tragen die
// command_id der Anfrage, lange Antworten kommen in Teilen mit has_next. Unaufgeforderte Nachrichten (Bildschirm)
// haben command_id 0.

import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import '../proto/flipper.pb.dart';
import 'channel.dart';

class RpcError implements Exception {
  final CommandStatus status;
  final String what;
  const RpcError(this.status, [this.what = '']);
  String get statusName => status.name;
  @override
  String toString() => what.isEmpty ? statusName : '$what: ${_explain(status)}';
}

String _explain(CommandStatus s) => switch (s) {
      CommandStatus.ERROR_STORAGE_NOT_EXIST => 'existiert nicht',
      CommandStatus.ERROR_STORAGE_EXIST => 'existiert bereits',
      CommandStatus.ERROR_STORAGE_DIR_NOT_EMPTY => 'Ordner ist nicht leer',
      CommandStatus.ERROR_STORAGE_NOT_READY => 'SD-Karte nicht bereit',
      CommandStatus.ERROR_STORAGE_DENIED => 'Zugriff verweigert',
      CommandStatus.ERROR_STORAGE_INVALID_NAME => 'ungültiger Name',
      CommandStatus.ERROR_BUSY => 'Gerät beschäftigt (App offen?)',
      CommandStatus.ERROR_APP_CANT_START => 'App lässt sich nicht starten',
      CommandStatus.ERROR_APP_SYSTEM_LOCKED => 'Gerät ist gesperrt oder eine App läuft',
      _ => s.name,
    };

class RpcTimeout implements Exception {
  final String what;
  const RpcTimeout(this.what);
  @override
  String toString() => 'Keine Antwort vom Gerät ($what)';
}

class RpcClosed implements Exception {
  final String reason;
  const RpcClosed(this.reason);
  @override
  String toString() => reason;
}

Uint8List encodeVarint(int value) {
  final out = <int>[];
  var v = value;
  while (true) {
    final b = v & 0x7F;
    v >>= 7;
    if (v != 0) {
      out.add(b | 0x80);
    } else {
      out.add(b);
      return Uint8List.fromList(out);
    }
  }
}

/// (Wert, Länge) oder null, wenn unvollständig.
(int, int)? decodeVarint(List<int> buf, [int pos = 0]) {
  var result = 0, shift = 0, i = pos;
  while (i < buf.length) {
    final b = buf[i++];
    result |= (b & 0x7F) << shift;
    if (b & 0x80 == 0) return (result, i - pos);
    shift += 7;
    if (shift > 63) throw const FormatException('Varint zu lang');
  }
  return null;
}

Uint8List frame(Main msg) {
  final data = msg.writeToBuffer();
  final len = encodeVarint(data.length);
  return Uint8List(len.length + data.length)
    ..setAll(0, len)
    ..setAll(len.length, data);
}

/// Größte Nachricht, die die Firmware schickt, liegt bei gut 1 KB (Bildschirm, 512-Byte-Dateiblöcke).
/// Alles deutlich darüber ist Müll im Datenstrom (z. B. Konsolentext) und wird übersprungen.
const maxFrameLength = 64 * 1024;

class FrameDecoder {
  final _buf = BytesBuilder(copy: false);
  Uint8List _pending = Uint8List(0);

  /// Anzahl verworfener Bytes/Nachrichten (Diagnose).
  int skippedBytes = 0, badFrames = 0;

  List<Main> feed(List<int> data) {
    if (_pending.isNotEmpty) _buf.add(_pending);
    _buf.add(data);
    var bytes = _buf.takeBytes();
    final out = <Main>[];
    var pos = 0;
    while (pos < bytes.length) {
      (int, int)? v;
      try {
        v = decodeVarint(bytes, pos);
      } on FormatException {
        v = (maxFrameLength + 1, 1);
      }
      if (v == null) break;
      final (len, n) = v;
      if (len > maxFrameLength) {
        // Kein gültiger Längenpräfix: ein Byte weiter neu aufsetzen statt für immer festzuhängen.
        pos++;
        skippedBytes++;
        continue;
      }
      if (bytes.length - pos - n < len) break;
      try {
        out.add(Main.fromBuffer(Uint8List.sublistView(bytes, pos + n, pos + n + len)));
      } catch (_) {
        // Kaputte Nachricht überspringen; vorher blieb der Decoder an ihr hängen und jede
        // weitere Antwort (auch das Live-Bild) ging verloren.
        badFrames++;
      }
      pos += n + len;
    }
    _pending = pos == 0 ? bytes : Uint8List.fromList(Uint8List.sublistView(bytes, pos));
    return out;
  }
}

class _Pending {
  final queue = Queue<Object>(); // Main oder Fehler
  Completer<void>? wake;
  void push(Object o) {
    queue.add(o);
    wake?.complete();
    wake = null;
  }
}

/// RPC-Client über einen [ByteChannel].
class RpcClient {
  final ByteChannel ch;
  final _dec = FrameDecoder();
  final _pending = <int, _Pending>{};
  late final StreamSubscription<Uint8List> _sub;
  int _nextId = 1;
  bool _closed = false;
  void Function(Main msg)? onUnsolicited;
  void Function(String reason)? onClosed;

  RpcClient(this.ch, {List<int> initial = const []}) {
    _sub = ch.input.listen(_onData, onError: (Object e) => _shutdown('Verbindung verloren: $e'),
        onDone: () => _shutdown('Gerät getrennt'));
    if (initial.isNotEmpty) _onData(initial);
  }

  bool get isOpen => !_closed;

  void _onData(List<int> data) {
    for (final m in _dec.feed(data)) {
      final p = _pending[m.commandId];
      if (p != null) {
        p.push(m);
      } else {
        try {
          onUnsolicited?.call(m);
        } catch (_) {
          // Ein Fehler im Bild-Callback darf den Empfang nicht abbrechen.
        }
      }
    }
  }

  void _shutdown(String reason) {
    if (_closed) return;
    _closed = true;
    for (final p in _pending.values) {
      p.push(RpcClosed(reason));
    }
    _pending.clear();
    onClosed?.call(reason);
  }

  Future<void> close({bool sendStop = true}) async {
    if (_closed) return;
    if (sendStop) {
      try {
        ch.write(frame(Main(commandId: _id(), stopSession: StopSession())));
      } catch (_) {}
    }
    final cb = onClosed;
    onClosed = null;
    _shutdown('Verbindung geschlossen');
    onClosed = cb;
    await _sub.cancel();
    await ch.close();
  }

  int _id() {
    final id = _nextId;
    _nextId = _nextId >= 0x7FFFFFF0 ? 1 : _nextId + 1;
    return id;
  }

  /// Sendet eine Anfrage (ein oder mehrere Teile) und liefert alle Antwortteile.
  /// Jeder Teil ist eine Funktion, die eine leere Main-Nachricht füllt; has_next wird automatisch gesetzt.
  Stream<Main> stream(Iterable<void Function(Main)> parts,
      {Duration timeout = const Duration(seconds: 10), String what = 'RPC'}) async* {
    if (_closed) throw const RpcClosed('Nicht verbunden');
    final id = _id();
    final p = _Pending();
    _pending[id] = p;
    try {
      final it = parts.iterator;
      var has = it.moveNext();
      var sent = 0;
      while (has) {
        final fill = it.current;
        has = it.moveNext();
        final m = Main(commandId: id, hasNext: has);
        fill(m);
        ch.write(frame(m));
        // Dem Lese-Isolate gelegentlich Luft lassen und frühe Fehlerantworten erkennen
        if (++sent % 16 == 0) await Future<void>.delayed(Duration.zero);
        if (p.queue.isNotEmpty) break;
      }
      while (true) {
        if (p.queue.isEmpty) {
          p.wake = Completer<void>();
          await p.wake!.future.timeout(timeout, onTimeout: () => throw RpcTimeout(what));
        }
        final item = p.queue.removeFirst();
        if (item is Main) {
          if (item.commandStatus != CommandStatus.OK) throw RpcError(item.commandStatus, what);
          yield item;
          if (!item.hasNext) return;
        } else {
          throw item;
        }
      }
    } finally {
      _pending.remove(id);
    }
  }

  Future<List<Main>> call(void Function(Main) fill,
          {Duration timeout = const Duration(seconds: 10), String what = 'RPC'}) =>
      stream([fill], timeout: timeout, what: what).toList();

  Future<Main> call1(void Function(Main) fill,
      {Duration timeout = const Duration(seconds: 10), String what = 'RPC'}) async {
    final l = await call(fill, timeout: timeout, what: what);
    return l.last;
  }

  /// Für Befehle ohne Antwort (Neustart).
  void sendNoReply(void Function(Main) fill) {
    final m = Main(commandId: _id());
    fill(m);
    ch.write(frame(m));
  }
}
