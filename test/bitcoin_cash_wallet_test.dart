import 'dart:io';

import 'package:bitcoin_base/bitcoin_base.dart' show CashToken, CashTokenUtils;
import 'package:blockchain_utils/blockchain_utils.dart';
import 'package:cupcake/coins/abstract/coin.dart';
import 'package:cupcake/coins/bitcoin_cash/address.dart';
import 'package:cupcake/coins/bitcoin_cash/amount.dart';
import 'package:cupcake/coins/bitcoin_cash/coin.dart';
import 'package:cupcake/coins/bitcoin_cash/creation/new_wallet.dart';
import 'package:cupcake/coins/bitcoin_cash/creation/restore_wallet.dart';
import 'package:cupcake/coins/bitcoin_cash/psbt.dart';
import 'package:cupcake/coins/bitcoin_cash/token.dart';
import 'package:cupcake/coins/bitcoin_cash/wallet.dart';
import 'package:cupcake/coins/bitcoin_cash/wallet_info.dart';
import 'package:cupcake/l10n/app_localizations.dart';
import 'package:cupcake/l10n/app_localizations_en.dart';
import 'package:cupcake/themes/base_theme.dart';
import 'package:cupcake/utils/filesystem.dart';
import 'package:cupcake/utils/types.dart';
import 'package:cupcake/utils/urqr.dart';
import 'package:cupcake/views/unconfirmed_transaction.dart';
import 'package:cupcake/views/widgets/urqr.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ur/cbor_lite.dart';
import 'package:ur/ur.dart';
import 'package:ur/ur_encoder.dart';

import 'bitcoin_cash_reference.dart';

const _pusd = '2469acc5afa4b10cb5b5c04afb89c3a3ffd61c5da9c01e26d00951cae2a02544';

BitcoinCashWallet _wallet({final String passphrase = ''}) =>
    BitcoinCashWallet(seed: referenceSeed, passphrase: passphrase, walletName: 'savings');

CashToken _token(final String category, final BigInt amount) => CashToken(
      category: category,
      amount: amount,
      bitfield: CashTokenUtils.buildBitfield(hasAmount: true),
    );

URQRData _request(final String psbt, {final String tag = 'psbt'}) {
  final cbor = CBOREncoder()..encodeBytes(Uint8List.fromList(BytesUtils.fromHexString(psbt)));
  final encoder = UREncoder(UR(tag, cbor.getBytes()), 120);
  final frames = <String>[];
  while (!encoder.isComplete) {
    frames.add(encoder.nextPart());
  }
  return URQRData.parse(frames);
}

void main() {
  final L = AppLocalizationsEn();

  setUpAll(() {
    baseStoragePath = Directory.systemTemp.createTempSync('cupcake_bch').path;
    Coin.L = L;
  });
  tearDownAll(() => Directory(baseStoragePath).deleteSync(recursive: true));

  group('keys', () {
    test('follow the path that Bitcoin Cash wallets use', () {
      expect(_wallet().xpub, referenceXpub);
      expect(_wallet().getCashAddress, referenceReceiveAddress);
      expect(_wallet(passphrase: 'other').xpub, isNot(referenceXpub));
    });

    test('reach the online wallet as a QR code without the seed', () async {
      final qr = Uri.parse(_wallet().connectCakeWalletQRCode.single);
      expect(qr.scheme, 'bitcoincash');
      expect(qr.queryParameters, {'xpub': referenceXpub, 'label': 'savings'});

      final details = await _wallet(passphrase: 'secret').seedDetails();
      expect(details.first.value, referenceSeed);
      final shown = details.where((final d) => d.type == WalletSeedDetailType.qr).single.value;
      expect(shown, isNot(contains('abandon')));
      expect(shown, isNot(contains('secret')));
    });
  });

  group('a wallet file', () {
    final coin = BitcoinCash();

    Future<BitcoinCashWalletInfo> restore(
      final String name, {
      final String passphrase = '',
    }) async {
      final outcome = await RestoreBitcoinCashWalletCreationMethod(
        L,
        walletPath: coin.getPathForWallet(name),
        walletPassword: '1234',
        passphrase: passphrase,
        seed: referenceSeed,
      ).create();
      expect(outcome.success, isTrue);
      return BitcoinCashWalletInfo(name);
    }

    test('gives the same wallet back, with any character in the passphrase', () async {
      final info = await restore('restored', passphrase: 'a;b;ü');
      expect(await info.checkWalletPassword('1234'), isTrue);
      expect(await info.checkWalletPassword('1235'), isFalse);

      final wallet = await coin.openWallet(info, password: '1234') as BitcoinCashWallet;
      expect(wallet.seed, referenceSeed);
      expect(wallet.passphrase, 'a;b;ü');
      expect(wallet.xpub, _wallet(passphrase: 'a;b;ü').xpub);
      expect(wallet.walletName, 'restored');
    });

    test('is not made from a wrong seed', () async {
      final outcome = await RestoreBitcoinCashWalletCreationMethod(
        L,
        walletPath: coin.getPathForWallet('wrong'),
        walletPassword: '1234',
        passphrase: '',
        seed: referenceSeed.replaceFirst('about', 'abandon'),
      ).create();
      expect(outcome.success, isFalse);
      expect(BitcoinCashWalletInfo('wrong').exists(), isFalse);
    });

    test('of a new wallet has a new seed of 12 words', () async {
      final seeds = <String>{};
      for (final name in ['new1', 'new2']) {
        final outcome = await CreateBitcoinCashWalletCreationMethod(
          L,
          walletPath: coin.getPathForWallet(name),
          walletPassword: '1234',
          passphrase: '',
          passphraseConfirm: '',
        ).create();
        final wallet = outcome.wallet! as BitcoinCashWallet;
        expect(wallet.seed.split(' '), hasLength(12));
        seeds.add(wallet.seed);
        final opened = await coin.openWallet(BitcoinCashWalletInfo(name), password: '1234');
        expect(opened.seed, wallet.seed);
      }
      expect(seeds, hasLength(2));
    });

    test('can be renamed, but not over another one or out of its folder', () async {
      final info = await restore('old');
      await restore('taken');

      await expectLater(info.renameWallet('old'), throwsException);
      await expectLater(info.renameWallet('taken'), throwsException);
      await expectLater(info.renameWallet('../outside'), throwsException);
      expect(info.exists(), isTrue);

      await info.renameWallet('renamed');
      expect(BitcoinCashWalletInfo('old').exists(), isFalse);
      expect(BitcoinCashWalletInfo('renamed').exists(), isTrue);
      expect((await coin.openWallet(info, password: '1234')).walletName, 'renamed');

      await info.deleteWallet();
      expect(BitcoinCashWalletInfo('renamed').exists(), isFalse);
    });

    test('is not made outside of its folder', () {
      for (final name in ['../outside', '..', '.', '', '/tmp/outside']) {
        expect(() => coin.getPathForWallet(name), throwsException, reason: name);
      }
    });
  });

  test('two payments to one address stay two', () {
    // The change goes to the address of the first output instead
    final psbt = BitcoinCashPsbt.parse(
      BytesUtils.fromHexString(
        referencePsbt.replaceFirst('0f7ccfb41439964c42e9fb881c88afd8df38ad2c', '11' * 20),
      ),
    );
    final shown = [
      for (final MapEntry(:key, :value) in _wallet().destinations(psbt).entries)
        (key.label.label, key.address, '$value'),
    ];
    expect(shown, [
      ('', referenceAddresses[0], '0.00050000'),
      ('', referenceAddresses[1], '0.00020000'),
      ('', referenceAddresses[2], '0.00010000'),
      ('OP_RETURN', 'cupcake', '0.00000000'),
      ('', referenceAddresses[0], '0.00024400'),
    ]);
  });

  group('the amount of a token', () {
    String amount(final String category, final BigInt amount) =>
        BitcoinCashTokenAmount(1000, _token(category, amount)).toString().split('\n').first;

    test('has the decimals that the token has', () {
      expect(amount(referenceMusd, BigInt.one), '0.000001 MUSD');
      expect(amount(referenceMusd, BigInt.from(999999)), '0.999999 MUSD');
      expect(amount(referenceMusd, BigInt.from(1000000)), '1.000000 MUSD');
      expect(amount(referenceMusd, CashTokenUtils.maxTokenAmount), '9223372036854.775807 MUSD');
      expect(amount(_pusd, BigInt.from(99)), '0.99 PUSD');
      expect(amount(_pusd, BigInt.from(100)), '1.00 PUSD');
    });

    test('is a number of units when nobody knows the token', () {
      expect(amount(referenceUnknownToken, BigInt.one), '1 units');
    });
  });

  group('signing refuses', () {
    test('a token in an output without an address', () {
      final psbt = BitcoinCashPsbt.parse(
        BytesUtils.fromHexString(
          // The NFT goes to an OP_RETURN, where nobody can spend it again
          referenceTokenPsbt.replaceFirst('ff05aa20', 'ff056a21'),
        ),
      );
      expect(
        () => _wallet().destinations(psbt),
        throwsA(predicate((final e) => '$e'.contains('Unknown recipient address'))),
      );
    });

    test('a script without an address', () {
      final psbt = BitcoinCashPsbt.parse(
        BytesUtils.fromHexString(referencePsbt.replaceFirst('096a0763', '09510763')),
      );
      expect(
        () => _wallet().destinations(psbt),
        throwsA(predicate((final e) => '$e'.contains('Unknown recipient address'))),
      );
    });
  });

  group('the screen', () {
    setUpAll(() async {
      // The font of the tests has wider letters than the one of the app
      final lato = FontLoader('Lato');
      for (final style in ['Regular', 'Medium', 'Semibold', 'Bold']) {
        lato.addFont(rootBundle.load('assets/fonts/Lato-$style.ttf'));
      }
      await lato.load();
    });

    Future<void> open(
      final WidgetTester tester,
      final Future<void> Function(BuildContext context) show,
    ) async {
      // A small phone, to see that nothing gets cut
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: BaseTheme.darkBaseTheme,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (final context) => TextButton(
              onPressed: () => show(context),
              child: const Text('scan'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('scan'));
      await tester.pumpAndSettle();
    }

    Future<void> scan(final WidgetTester tester, final String psbt) =>
        open(tester, (final context) => _wallet().handleUR(context, _request(psbt)));

    List<String> texts(final WidgetTester tester) => tester
        .widgetList<RichText>(find.byType(RichText))
        .map((final text) => text.text.toPlainText().replaceAll(' ', ''))
        .toList();

    /// Swipes and reads the signed payment from the QR code.
    Future<String> confirm(final WidgetTester tester) async {
      final slider = find.text(L.swipe_to_confirm);
      expect(tester.getBottomLeft(slider).dy, lessThan(568));
      await tester.timedDrag(
        find.byIcon(Icons.arrow_forward),
        const Offset(300, 0),
        const Duration(milliseconds: 300),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));

      final frames = tester.widget<URQR>(find.byType(URQR)).frames;
      expect(frames.length, greaterThan(1));
      expect(frames.every((final frame) => frame.startsWith('ur:psbt/')), isTrue);

      await tester.pumpWidget(const SizedBox());
      return BytesUtils.toHexString(URQRData.parse(frames).data);
    }

    testWidgets('shows everything and gives the signed payment as a QR code', (final tester) async {
      await scan(tester, referencePsbt);

      expect(
        texts(tester),
        containsAllInOrder([
          ...['Fee', '0.00000600'],
          ...['Address', '0.00050000', referenceAddresses[0]],
          ...['Address', '0.00020000', referenceAddresses[1]],
          ...['Address', '0.00010000', referenceAddresses[2]],
          ...['OP_RETURN', '0.00000000', 'cupcake'],
          ...['Change', '0.00024400', referenceAddresses[3]],
        ]),
      );

      expect(await confirm(tester), referenceSignedPsbt);
    });

    testWidgets('shows CashTokens with what they are', (final tester) async {
      await scan(tester, referenceTokenPsbt);

      expect(
        texts(tester),
        containsAllInOrder([
          ...['Fee', '0.00000800'],
          ...['Address', '12.340000MUSD\n0.00001000BCH', referenceTokenAddresses[0]],
          ...['Address', '5units\n1NFT\n0.00001000BCH'],
          '${referenceTokenAddresses[1]}\nUnknowntoken$referenceUnknownToken\nNFT(mutable)01ff',
          ...['Change', '87.660000MUSD\n0.00001000BCH', referenceTokenAddresses[2]],
          ...['Change', '0.00043000', referenceTokenAddresses[3]],
        ]),
      );
      expect(tester.takeException(), isNull);
      expect(await confirm(tester), referenceSignedTokenPsbt);
    });

    testWidgets('has room for the largest amount of a token', (final tester) async {
      final most = CashTokenUtils.maxTokenAmount;
      await open(
        tester,
        (final context) => UnconfirmedTransactionView(
          wallet: _wallet(),
          fee: BitcoinCashAmount(800),
          destMap: {
            for (final category in [referenceMusd, referenceUnknownToken])
              BitcoinCashAddress(ChangeLabel(), category):
                  BitcoinCashTokenAmount(1000, _token(category, most)),
          },
          confirmCallback: (final _) {},
          cancelCallback: (final _) {},
        ).pushReplacement(context),
      );

      expect(tester.takeException(), isNull);
      expect(texts(tester), contains('9223372036854.775807MUSD\n0.00001000BCH'));
      expect(texts(tester), contains('9223372036854775807units\n0.00001000BCH'));
    });

    testWidgets('shows a memo as it is, not in groups like an address', (final tester) async {
      // The groups of an address have six letters and would cut this emoji into halves
      final request = referencePsbt
          .replaceFirst('70736274ff0100fdfe00', '70736274ff0100fd0001')
          .replaceFirst('096a0763757063616b65', '0b6a0968656c6c6ff09f918d');
      await scan(tester, request);

      expect(tester.takeException(), isNull);
      expect(find.text('hello\u{1f44d}', findRichText: true), findsOneWidget);
    });
  });
}
