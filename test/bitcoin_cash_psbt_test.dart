import 'package:bip39/bip39.dart' as bip39;
import 'package:blockchain_utils/blockchain_utils.dart';
import 'package:cupcake/coins/bitcoin_cash/psbt.dart';
import 'package:flutter_test/flutter_test.dart';

import 'bitcoin_cash_reference.dart';

Bip32Slip10Secp256k1 _account({final String passphrase = ''}) => Bip32Slip10Secp256k1.fromSeed(
      bip39.mnemonicToSeed(referenceSeed, passphrase: passphrase),
    ).derivePath("m/44'/145'/0'") as Bip32Slip10Secp256k1;

BitcoinCashPsbt _parse(final String hex) => BitcoinCashPsbt.parse(BytesUtils.fromHexString(hex));

/// [referencePsbt] with [from] replaced, which has to be in there exactly [times] times.
String _changed(final String from, final String to, {final int times = 1}) {
  expect(from.allMatches(referencePsbt), hasLength(times));
  return referencePsbt.replaceAll(from, to);
}

/// Changes the first previous transaction and lets the input point to the new id.
String _changedPrevious(final String from, final String to) {
  const start = '0100770200000001';
  final offset = referencePsbt.indexOf(start) + 6;
  final previous = referencePsbt.substring(offset, offset + 0x77 * 2);
  expect(from.length, to.length);
  expect(from.allMatches(previous), hasLength(1));

  String id(final String hex) =>
      BytesUtils.toHexString(QuickCrypto.sha256DoubleHash(BytesUtils.fromHexString(hex)));
  final changed = previous.replaceFirst(from, to);
  return _changed(previous, changed).replaceFirst(id(previous), id(changed));
}

Matcher _refuses(final String message) => throwsA(
      isA<BitcoinCashPsbtException>().having((final e) => e.message, 'message', contains(message)),
    );

void main() {
  final account = _account();

  group('a payment', () {
    test('shows every output in the order of the transaction', () {
      final psbt = _parse(referencePsbt);
      final recipients = psbt.recipients(account);

      expect(psbt.fee, 600);
      expect(psbt.hasTokens, isFalse);
      expect(recipients.map((final r) => r.amount), [50000, 20000, 10000, 0, 24400]);
      expect(recipients.map((final r) => r.address).nonNulls, referenceAddresses);
      expect(recipients.map((final r) => r.memo), [null, null, null, 'cupcake', null]);
      expect(recipients.map((final r) => r.isChange), [false, false, false, false, true]);
    });

    test('is signed like libauth signs it', () {
      final signed = _parse(referencePsbt).sign(account);
      expect(BytesUtils.toHexString(signed), referenceSignedPsbt);
    });

    test('is signed the same without the optional fields', () {
      final psbt = _parse(_changed('01030441000000', '', times: 2));
      expect(BytesUtils.toHexString(psbt.sign(account)), referenceSignedPsbt);
    });

    test('of another wallet is refused', () {
      final psbt = _parse(referencePsbt);
      expect(
        () => psbt.sign(_account(passphrase: 'other')),
        _refuses('does not belong to this wallet'),
      );
    });

    test('with an input of another key is refused', () {
      // The path of the first input says 0/1 instead of 0/0
      final psbt = _parse(
        _changed('91000080000000800000000000000000', '91000080000000800000000001000000'),
      );
      expect(() => psbt.sign(account), _refuses('does not belong to this wallet'));
    });
  });

  group('change', () {
    test('is not taken from a path that does not lead to the address', () {
      final psbt = _parse(_changed('0100000007000000', '0100000008000000'));
      final last = psbt.recipients(account).last;
      expect(last.isChange, isFalse);
      expect(last.address, referenceAddresses.last);
    });

    test('is not taken from a chain that wallets do not use', () {
      final psbt = _parse(_changed('0100000007000000', '0200000007000000'));
      expect(psbt.recipients(account).last.isChange, isFalse);
    });

    test('is not taken from so far up the chain that no wallet would find it', () {
      for (final (index, path, isChange) in [
        (9999, '0f270000', true),
        (10000, '10270000', false),
      ]) {
        final child = account.childKey(Bip32KeyIndex(1)).childKey(Bip32KeyIndex(index));
        final keyHash = BytesUtils.toHexString(QuickCrypto.hash160(child.publicKey.compressed));
        final psbt = _parse(
          _changed('0100000007000000', '01000000$path').replaceFirst(
            '0f7ccfb41439964c42e9fb881c88afd8df38ad2c',
            keyHash,
          ),
        );
        expect(psbt.recipients(account).last.isChange, isChange, reason: '$index');
      }
    });

    test('is not taken from another wallet', () {
      final recipients = _parse(referencePsbt).recipients(_account(passphrase: 'other'));
      expect(recipients.any((final r) => r.isChange), isFalse);
    });
  });

  group('the fee', () {
    // 50000 plus the fee of 600
    test('may be zero', () {
      expect(_parse(_changed('50c3000000000000', 'a8c5000000000000')).fee, 0);
    });

    test('may not be one satoshi below zero', () {
      final psbt = _parse(_changed('50c3000000000000', 'a9c5000000000000'));
      expect(() => psbt.fee, _refuses('spends more than its inputs hold'));
    });

    test('does not trust a wrong amount of an input', () {
      // One satoshi more than the coin holds
      expect(
        () => _parse(_changed('60ea000000000000', '61ea000000000000')),
        _refuses('does not match its input'),
      );
    });

    test('follows the amount of the previous transaction', () {
      final psbt = _parse(_changedPrevious('60ea000000000000', '61ea000000000000'));
      expect(psbt.fee, 601);
    });
  });

  group('an amount', () {
    test('may be all coins there are', () {
      final psbt = _parse(_changed('50c3000000000000', '0040075af0750700'));
      expect(psbt.recipients(account).first.amount, 2100000000000000);
    });

    test('may not be one satoshi more', () {
      final psbt = _parse(_changed('50c3000000000000', '0140075af0750700'));
      expect(() => psbt.recipients(account), _refuses('broken amount'));
    });

    test('may not be below zero', () {
      for (final amount in ['ffffffffffffffff', '0000000000000080']) {
        final psbt = _parse(_changed('50c3000000000000', amount));
        expect(() => psbt.recipients(account), _refuses('broken amount'));
        expect(() => psbt.fee, _refuses('broken amount'));
      }
    });
  });

  group('a memo', () {
    String? memo(final String script) =>
        _parse(_changed('6a0763757063616b65', script)).recipients(account)[3].memo;

    test('joins the texts of more pushes', () {
      expect(memo('6a026269046e63616b'), 'bi ncak');
    });

    test('reads a push with its own length byte', () {
      expect(memo('6a4c06757063616b65'), 'upcake');
    });

    test('is hex when it is not text', () {
      expect(memo('6a07ff757063616b65'), '07ff757063616b65');
    });

    test('is hex when it could change how the screen looks', () {
      expect(memo('6a07630a7063616b65'), '07630a7063616b65');
      expect(memo('6a0763e280ae616b65'), '0763e280ae616b65');
      expect(memo('6a0763e385a4616b65'), '0763e385a4616b65');
      expect(memo('6a0763f3a081816b65'), '0763f3a081816b65');
    });

    test('is hex when a push is cut', () {
      expect(memo('6a0863757063616b65'), '0863757063616b65');
    });
  });

  group('is refused:', () {
    test('any other signature type', () {
      for (final type in ['01', '40', '42', '43', '61', 'c1']) {
        expect(
          () => _parse(_changed('01030441000000', '010304${type}000000', times: 2)),
          _refuses('Unsupported signature type'),
        );
      }
    });

    test('a missing previous transaction', () {
      expect(
        () => _parse(_changed('0100770200000001', '01fc770200000001')),
        _refuses('previous transaction of an input is missing'),
      );
    });

    test('a field that is there twice', () {
      expect(
        () => _parse(_changed('01030441000000', '0103044100000001030441000000', times: 2)),
        _refuses('a field twice'),
      );
    });

    test('an input that is signed already', () {
      final hex = _changed('0100fdfe00', '0100fdff00').replaceFirst('00feffffff', '0151feffffff');
      expect(() => _parse(hex), _refuses('signed already'));
      for (final field in ['07', '08']) {
        expect(
          () => _parse(_changed('01030441000000', '0103044100000001${field}0151', times: 2)),
          _refuses('signed already'),
        );
      }
    });

    test('another version', () {
      const end = 'b912060000';
      expect(_parse(_changed(end, 'b912060001fb040000000000')).fee, 600);
      expect(
        () => _parse(_changed(end, 'b912060001fb040200000000')),
        _refuses('Only PSBT version 0'),
      );
    });

    test('something else than a PSBT', () {
      expect(() => _parse('70736274fe${referencePsbt.substring(10)}'), _refuses('not a PSBT'));
    });

    test('data after the end', () {
      expect(() => _parse('${referencePsbt}00'), _refuses('data after its end'));
    });

    test('a request that is cut anywhere', () {
      final bytes = BytesUtils.fromHexString(referencePsbt);
      for (var length = 0; length < bytes.length; length++) {
        expect(
          () => BitcoinCashPsbt.parse(bytes.sublist(0, length)),
          throwsA(isA<BitcoinCashPsbtException>()),
          reason: 'cut after $length bytes',
        );
      }
    });
  });

  group('CashTokens', () {
    test('are seen in an output', () {
      expect(_parse(_changed('096a0763', '09ef0763')).hasTokens, isTrue);
    });

    test('are seen in a coin that is spent', () {
      expect(_parse(_changedPrevious('1976a914086a', '19efa914086a')).hasTokens, isTrue);
    });

    test('are not signed', () {
      final psbt = _parse(_changed('096a0763', '09ef0763'));
      expect(() => psbt.sign(account), _refuses('CashTokens are not supported yet'));
    });
  });
}
