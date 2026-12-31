import 'dart:convert';

import 'package:bitcoin_base/bitcoin_base.dart';
import 'package:blockchain_utils/blockchain_utils.dart';
import 'package:flutter/foundation.dart';

/// SIGHASH_ALL | SIGHASH_FORKID, the only signature type this wallet makes.
///
/// It covers the amount of every coin that is spent, so a payment signed with a wrong amount is
/// not valid.
const _sighashAllForkId = 0x41;

const _globalUnsignedTx = 0x00;
const _globalVersion = 0xfb;
const _inputPreviousTx = 0x00;
const _inputPartialSignature = 0x02;
const _inputSighashType = 0x03;
const _inputRedeemScript = 0x04;
const _inputDerivation = 0x06;
const _inputFinalScriptSig = 0x07;
const _inputFinalWitness = 0x08;
const _outputDerivation = 0x02;

const _opReturn = 0x6a;

/// No wallet restored from the seed looks for coins this far up the change chain.
const _changeIndexLimit = 10000;

class BitcoinCashPsbtException implements Exception {
  const BitcoinCashPsbtException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// A payment that another wallet prepared, as a PSBT of version 0 (BIP174).
///
/// Everything that is shown or signed comes from the raw bytes. The id of every previous
/// transaction is checked, so the amounts and with them the fee do not depend on what the online
/// wallet claims.
class BitcoinCashPsbt {
  BitcoinCashPsbt._(this._global, this._transaction, this._inputs, this._outputs, this._spent);

  factory BitcoinCashPsbt.parse(final List<int> bytes) {
    try {
      return BitcoinCashPsbt._parse(bytes);
    } on RangeError {
      throw const BitcoinCashPsbtException("The transaction request is incomplete.");
    }
  }

  factory BitcoinCashPsbt._parse(final List<int> bytes) {
    final reader = _Reader(Uint8List.fromList(bytes));
    if (!BytesUtils.bytesEqual(reader.take(_magic.length), _magic)) {
      throw const BitcoinCashPsbtException("This is not a PSBT.");
    }

    final global = _KeyMap.read(reader);
    final version = global.single(_globalVersion);
    final rawTransaction = global.single(_globalUnsignedTx);
    if (rawTransaction == null || (version != null && version.any((final byte) => byte != 0))) {
      throw const BitcoinCashPsbtException("Only PSBT version 0 is supported.");
    }

    final transaction = _Transaction.parse(rawTransaction);
    final inputs = [for (final _ in transaction.inputs) _KeyMap.read(reader)];
    final outputs = [for (final _ in transaction.outputs) _KeyMap.read(reader)];
    if (!reader.isDone) {
      throw const BitcoinCashPsbtException("The transaction request has data after its end.");
    }

    final spent = [
      for (var i = 0; i < inputs.length; i++) _spentOutput(transaction.inputs[i], inputs[i]),
    ];
    if (!mapEquals(_countTokens(spent), _countTokens(transaction.outputs))) {
      throw const BitcoinCashPsbtException(
        "Refusing to sign. The transaction would create or destroy CashTokens.",
      );
    }

    return BitcoinCashPsbt._(global, transaction, inputs, outputs, spent);
  }

  static const _magic = [0x70, 0x73, 0x62, 0x74, 0xff];

  final _KeyMap _global;
  final _Transaction _transaction;
  final List<_KeyMap> _inputs;
  final List<_KeyMap> _outputs;

  /// The coins that the inputs spend, in the order of the inputs.
  final List<_Output> _spent;

  static _Output _spentOutput(final _Input input, final _KeyMap map) {
    if (input.scriptSig.isNotEmpty ||
        map.single(_inputFinalScriptSig) != null ||
        map.single(_inputFinalWitness) != null) {
      throw const BitcoinCashPsbtException("The transaction is signed already.");
    }

    final sighashType = map.single(_inputSighashType);
    if (sighashType != null && _Reader(sighashType).uint32() != _sighashAllForkId) {
      throw const BitcoinCashPsbtException("Refusing to sign. Unsupported signature type.");
    }

    final rawPrevious = map.single(_inputPreviousTx);
    if (rawPrevious == null) {
      throw const BitcoinCashPsbtException("The previous transaction of an input is missing.");
    }
    if (!BytesUtils.bytesEqual(QuickCrypto.sha256DoubleHash(rawPrevious), input.txId)) {
      throw const BitcoinCashPsbtException("The previous transaction does not match its input.");
    }

    return _Transaction.parse(rawPrevious).outputs[input.index];
  }

  /// How much of every category there is, and how many of every NFT.
  static Map<String, BigInt> _countTokens(final List<_Output> outputs) {
    final counts = <String, BigInt>{};
    void count(final String what, final BigInt amount) =>
        counts.update(what, (final sum) => sum + amount, ifAbsent: () => amount);

    for (final token in outputs.map((final output) => output.token).nonNulls) {
      count(token.category, token.amount);
      if (token.hasNFT) {
        count("${token.category} ${token.capability} ${token.commitmentInHex}", BigInt.one);
      }
    }
    return counts;
  }

  int get fee {
    final fee = _sum(_spent) - _sum(_transaction.outputs);
    if (fee < 0) {
      throw const BitcoinCashPsbtException("The transaction spends more than its inputs hold.");
    }
    return fee;
  }

  static int _sum(final List<_Output> outputs) =>
      outputs.fold(0, (final sum, final output) => sum + output.amount);

  /// The outputs in the order of the transaction. [account] finds the ones that come back.
  List<BitcoinCashPsbtOutput> recipients(final Bip32Slip10Secp256k1 account) => [
        for (var i = 0; i < _outputs.length; i++)
          BitcoinCashPsbtOutput(
            address: _transaction.outputs[i].address,
            memo: _transaction.outputs[i].memo,
            amount: _transaction.outputs[i].amount,
            token: _transaction.outputs[i].token,
            isChange: _outputs[i].findKey(
                  account,
                  _outputDerivation,
                  _transaction.outputs[i].publicKeyHash,
                  indexLimit: _changeIndexLimit,
                ) !=
                null,
          ),
      ];

  /// The same request with every input signed and finalized.
  Uint8List sign(final Bip32Slip10Secp256k1 account) {
    final signedInputs = <_KeyMap>[];
    for (var i = 0; i < _inputs.length; i++) {
      final key = _inputs[i].findKey(account, _inputDerivation, _spent[i].publicKeyHash);
      if (key == null) {
        throw const BitcoinCashPsbtException("An input does not belong to this wallet.");
      }

      final signature =
          ECPrivate.fromBytes(key.privateKey.raw).signInput(_digest(i), sigHash: _sighashAllForkId);

      final signedInput = _inputs[i].without([
        _inputPartialSignature,
        _inputSighashType,
        _inputRedeemScript,
        _inputDerivation,
      ]);
      signedInput.add([
        _inputFinalScriptSig,
      ], [
        ..._push(BytesUtils.fromHexString(signature)),
        ..._push(key.publicKey.compressed),
      ]);
      signedInputs.add(signedInput);
    }

    return Uint8List.fromList([
      ..._magic,
      for (final map in [_global, ...signedInputs, ..._outputs]) ...map.toBytes(),
    ]);
  }

  // A signature and a public key both fit a push of a single byte
  static List<int> _push(final List<int> data) => [data.length, ...data];

  List<int> _digest(final int index) {
    final input = _transaction.inputs[index];
    final spent = _spent[index];

    return QuickCrypto.sha256DoubleHash([
      ..._transaction.version,
      ...QuickCrypto.sha256DoubleHash([
        for (final input in _transaction.inputs) ...input.outpoint,
      ]),
      ...QuickCrypto.sha256DoubleHash([
        for (final input in _transaction.inputs) ...input.sequence,
      ]),
      ...input.outpoint,
      ...?spent.token?.toBytes(),
      ...IntUtils.encodeVarint(spent.script.length),
      ...spent.script,
      ...spent.amountBytes,
      ...input.sequence,
      ...QuickCrypto.sha256DoubleHash([
        for (final output in _transaction.outputs) ...output.bytes,
      ]),
      ..._transaction.locktime,
      ...IntUtils.toBytes(_sighashAllForkId, length: 4, byteOrder: Endian.little),
    ]);
  }
}

class BitcoinCashPsbtOutput {
  BitcoinCashPsbtOutput({
    required this.address,
    required this.memo,
    required this.amount,
    required this.token,
    required this.isChange,
  });

  /// Null for a script that has no address.
  final String? address;

  /// The data of an OP_RETURN output, as text where it is text.
  final String? memo;
  final int amount;
  final CashToken? token;
  final bool isChange;
}

class _KeyMap {
  _KeyMap(this._entries);

  factory _KeyMap.read(final _Reader reader) {
    final entries = <(Uint8List, Uint8List)>[];
    final seen = <String>{};

    while (true) {
      final key = reader.take(reader.varint());
      if (key.isEmpty) return _KeyMap(entries);
      if (!seen.add(BytesUtils.toHexString(key))) {
        throw const BitcoinCashPsbtException("The transaction request has a field twice.");
      }
      entries.add((key, reader.take(reader.varint())));
    }
  }

  final List<(Uint8List, Uint8List)> _entries;

  /// The value of a field that has no key data.
  Uint8List? single(final int type) {
    for (final (key, value) in _entries) {
      if (key.length == 1 && key.first == type) return value;
    }
    return null;
  }

  /// The key of [account] that owns [publicKeyHash], if this map has the path to it.
  Bip32Slip10Secp256k1? findKey(
    final Bip32Slip10Secp256k1 account,
    final int derivationType,
    final List<int>? publicKeyHash, {
    final int indexLimit = 0x80000000,
  }) {
    if (publicKeyHash == null) return null;

    for (final (key, value) in _entries) {
      // Four bytes for the fingerprint, then four for every step of the path. The account is
      // known already, so only the last two steps count
      if (key.first != derivationType || value.length < 12 || value.length % 4 != 0) continue;

      final reader = _Reader(value)..skip(value.length - 8);
      final chain = reader.uint32();
      final index = reader.uint32();
      if (chain > 1 || index >= indexLimit) continue;

      final child = account.childKey(Bip32KeyIndex(chain)).childKey(Bip32KeyIndex(index));
      if (BytesUtils.bytesEqual(
        QuickCrypto.hash160(child.publicKey.compressed),
        publicKeyHash,
      )) {
        return child;
      }
    }
    return null;
  }

  _KeyMap without(final List<int> types) => _KeyMap([
        for (final entry in _entries)
          if (!types.contains(entry.$1.first)) entry,
      ]);

  void add(final List<int> key, final List<int> value) =>
      _entries.add((Uint8List.fromList(key), Uint8List.fromList(value)));

  List<int> toBytes() => [
        for (final (key, value) in _entries) ...[
          ...IntUtils.encodeVarint(key.length),
          ...key,
          ...IntUtils.encodeVarint(value.length),
          ...value,
        ],
        0x00,
      ];
}

class _Transaction {
  _Transaction(this.version, this.inputs, this.outputs, this.locktime);

  factory _Transaction.parse(final Uint8List bytes) {
    final reader = _Reader(bytes);
    final version = reader.take(4);
    final inputs = [
      for (var count = reader.varint(); count > 0; count--) _Input.read(reader),
    ];
    final outputs = [
      for (var count = reader.varint(); count > 0; count--) _Output.read(reader),
    ];
    final locktime = reader.take(4);
    if (inputs.isEmpty || outputs.isEmpty || !reader.isDone) {
      throw const BitcoinCashPsbtException("The transaction request holds a broken transaction.");
    }
    return _Transaction(version, inputs, outputs, locktime);
  }

  final Uint8List version;
  final List<_Input> inputs;
  final List<_Output> outputs;
  final Uint8List locktime;
}

class _Input {
  _Input(this.outpoint, this.scriptSig, this.sequence);

  factory _Input.read(final _Reader reader) =>
      _Input(reader.take(36), reader.take(reader.varint()), reader.take(4));

  final Uint8List outpoint;
  final Uint8List scriptSig;
  final Uint8List sequence;

  Uint8List get txId => Uint8List.sublistView(outpoint, 0, 32);
  int get index => (_Reader(outpoint)..skip(32)).uint32();
}

class _Output {
  _Output(this.bytes, this.amountBytes, this.token, this.script);

  factory _Output.read(final _Reader reader) {
    final start = reader.position;
    final amountBytes = reader.take(8);
    final tokenAndScript = reader.take(reader.varint());
    final (token, length) = _readToken(tokenAndScript);
    return _Output(
      reader.since(start),
      amountBytes,
      token,
      Uint8List.sublistView(tokenAndScript, length),
    );
  }

  /// The token in front of a script, and how many bytes it takes.
  static (CashToken?, int) _readToken(final Uint8List bytes) {
    try {
      final result = CashToken.fromRaw(bytes);
      final (token, length) = (result.item1, result.item2);
      if (token == null || BytesUtils.bytesEqual(token.toBytes(), bytes.sublist(0, length))) {
        return (token, length);
      }
    } catch (_) {
      // The library throws different errors, depending on what is wrong
    }
    throw const BitcoinCashPsbtException("The transaction request holds a broken CashToken.");
  }

  final Uint8List bytes;
  final Uint8List amountBytes;
  final CashToken? token;

  /// The locking script without the token in front of it.
  final Uint8List script;

  int get amount {
    final reader = _Reader(amountBytes);
    final low = reader.uint32();
    final amount = reader.uint32() * 0x100000000 + low;
    // Eight bytes can also hold a number below zero
    if (amount < 0 || amount > _maxMoney) {
      throw const BitcoinCashPsbtException("The transaction request holds a broken amount.");
    }
    return amount;
  }

  static const _maxMoney = 21000000 * 100000000;

  /// OP_DUP OP_HASH160 <20 bytes> OP_EQUALVERIFY OP_CHECKSIG
  Uint8List? get publicKeyHash => _hashBetween([0x76, 0xa9, 0x14], 20, [0x88, 0xac]);

  Uint8List? _hashBetween(final List<int> before, final int length, final List<int> after) {
    if (script.length != before.length + length + after.length) return null;
    final end = before.length + length;
    if (!BytesUtils.bytesEqual(script.sublist(0, before.length), before)) return null;
    if (!BytesUtils.bytesEqual(script.sublist(end), after)) return null;
    return Uint8List.sublistView(script, before.length, end);
  }

  String? get address {
    final keyHash = publicKeyHash;
    // OP_HASH160 <20 bytes> OP_EQUAL and OP_HASH256 <32 bytes> OP_EQUAL
    final scriptHash = _hashBetween([0xa9, 0x14], 20, [0x87]);
    final scriptHash32 = _hashBetween([0xaa, 0x20], 32, [0x87]);

    // An address that can receive tokens has a type of its own
    final hasToken = token != null;
    final BitcoinBaseAddress address;
    if (keyHash != null) {
      address = P2pkhAddress.fromHash160(
        h160: BytesUtils.toHexString(keyHash),
        type: hasToken ? P2pkhAddressType.p2pkhwt : P2pkhAddressType.p2pkh,
      );
    } else if (scriptHash != null) {
      address = P2shAddress.fromHash160(
        h160: BytesUtils.toHexString(scriptHash),
        type: hasToken ? P2shAddressType.p2pkhInP2shwt : P2shAddressType.p2pkhInP2sh,
      );
    } else if (scriptHash32 != null) {
      address = P2shAddress.fromHash160(
        h160: BytesUtils.toHexString(scriptHash32),
        type: hasToken ? P2shAddressType.p2pkhInP2sh32wt : P2shAddressType.p2pkhInP2sh32,
      );
    } else {
      return null;
    }
    return address.toAddress(BitcoinCashNetwork.mainnet);
  }

  String? get memo {
    if (script.isEmpty || script.first != _opReturn) return null;

    final data = Uint8List.sublistView(script, 1);
    try {
      final reader = _Reader(data);
      final parts = <String>[];
      while (!reader.isDone) {
        final text = utf8.decode(reader.push());
        if (text.contains(_controlCharacters)) throw const FormatException();
        parts.add(text);
      }
      return parts.join(" ");
    } catch (_) {
      return BytesUtils.toHexString(data);
    }
  }

  // Control characters, the marks that change the direction of a text, and letters nobody can see
  static final _controlCharacters = RegExp(
    "[\u0000-\u001f\u007f-\u009f\u00ad\u061c\u115f\u1160\u180b-\u180e\u200b-\u200f\u2028-\u202e"
    "\u2060-\u206f\u3164\ufeff\uffa0\u{e0000}-\u{e0fff}]",
    unicode: true,
  );
}

class _Reader {
  _Reader(this._bytes);

  final Uint8List _bytes;
  int position = 0;

  bool get isDone => position == _bytes.length;

  void skip(final int length) => take(length);

  Uint8List take(final int length) {
    final part = Uint8List.sublistView(_bytes, position, position + length);
    position += length;
    return part;
  }

  Uint8List since(final int start) => Uint8List.sublistView(_bytes, start, position);

  int _littleEndian(final int length) {
    var value = 0;
    for (final byte in take(length).reversed) {
      value = value * 256 + byte;
    }
    return value;
  }

  int uint32() => _littleEndian(4);

  int varint() {
    final first = _littleEndian(1);
    if (first < 0xfd) return first;
    if (first == 0xfd) return _littleEndian(2);
    if (first == 0xfe) return _littleEndian(4);
    throw const BitcoinCashPsbtException("The transaction request holds a broken length.");
  }

  /// The data of one push in a script.
  Uint8List push() {
    final opcode = _littleEndian(1);
    if (opcode <= 0x4b) return take(opcode);
    if (opcode == 0x4c) return take(_littleEndian(1));
    if (opcode == 0x4d) return take(_littleEndian(2));
    throw const FormatException("not a push");
  }
}
