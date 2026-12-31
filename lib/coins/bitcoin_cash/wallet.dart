import 'package:bip39/bip39.dart' as bip39;
import 'package:bitcoin_base/bitcoin_base.dart' hide BitcoinCashAddress;
import 'package:blockchain_utils/blockchain_utils.dart';
import 'package:cupcake/coins/abstract/address.dart';
import 'package:cupcake/coins/abstract/coin.dart';
import 'package:cupcake/coins/abstract/wallet.dart';
import 'package:cupcake/coins/abstract/wallet_info.dart';
import 'package:cupcake/coins/abstract/wallet_seed_detail.dart';
import 'package:cupcake/coins/bitcoin_cash/address.dart';
import 'package:cupcake/coins/bitcoin_cash/amount.dart';
import 'package:cupcake/coins/bitcoin_cash/coin.dart';
import 'package:cupcake/coins/bitcoin_cash/psbt.dart';
import 'package:cupcake/coins/bitcoin_cash/token.dart';
import 'package:cupcake/coins/bitcoin_cash/wallet_info.dart';
import 'package:cupcake/utils/types.dart';
import 'package:cupcake/utils/urqr.dart';
import 'package:cupcake/views/animated_qr_page.dart';
import 'package:cupcake/views/unconfirmed_transaction.dart';
import 'package:flutter/cupertino.dart';
import 'package:path/path.dart' as p;
import 'package:ur/cbor_lite.dart';
import 'package:ur/ur.dart';
import 'package:ur/ur_encoder.dart';

class BitcoinCashWallet implements CoinWallet {
  factory BitcoinCashWallet({
    required final String seed,
    required final String passphrase,
    required final String walletName,
  }) =>
      BitcoinCashWallet._(
        seed: seed,
        passphrase: passphrase,
        walletName: walletName,
        accountHd: Bip32Slip10Secp256k1.fromSeed(
          bip39.mnemonicToSeed(seed, passphrase: passphrase),
        ).derivePath("m/44'/145'/0'") as Bip32Slip10Secp256k1,
      );

  const BitcoinCashWallet._({
    required this.seed,
    required this.passphrase,
    required final String walletName,
    required this.accountHd,
  }) : _walletName = walletName;

  final Bip32Slip10Secp256k1 accountHd;

  @override
  List<String> get connectCakeWalletQRCode => [publicUri.toString()];

  @override
  int get addressIndex => 0;

  @override
  Future<void> close() async {} // no need

  @override
  Coin get coin => BitcoinCash();

  @override
  int getAccountId() {
    return 0;
  }

  @override
  String get getAccountLabel => "Primary Address";

  @override
  int getAccountsCount() => 1;

  @override
  int getBalance() => -1;

  @override
  String getBalanceString() {
    final balance = getBalance();
    return (balance / 1e8).toStringAsFixed(8);
  }

  String get getCashAddress {
    final hd = accountHd.derivePath("0/0");
    return ECPublic.fromBip32(hd.publicKey).toP2pkhAddress().toAddress(BitcoinCashNetwork.mainnet);
  }

  @override
  Future<void> handleUR(final BuildContext context, final URQRData ur) async {
    switch (ur.tag) {
      case 'psbt' || '':
        final psbt = BitcoinCashPsbt.parse(ur.data);
        final destMap = destinations(psbt);

        await UnconfirmedTransactionView(
          wallet: this,
          destMap: destMap,
          fee: BitcoinCashAmount(psbt.fee),
          confirmCallback: (final BuildContext context) async {
            final sourceBytes = psbt.sign(accountHd);
            final cborEncoder = CBOREncoder();
            cborEncoder.encodeBytes(sourceBytes);
            final ur = UR("psbt", cborEncoder.getBytes());
            final encoded = UREncoder(ur, 120);
            final List<String> values = [];
            while (!encoded.isComplete) {
              values.add(encoded.nextPart());
            }
            if (!context.mounted) return;
            await AnimatedURPage(
              urqrList: {"signedTx": values},
              currentWallet: this,
            ).pushReplacement(context);
          },
          cancelCallback: (final BuildContext context) => Navigator.of(context).pop(),
        ).pushReplacement(context);
        break;
      default:
        throw Exception("Unable to handle '${ur.tag}' UR tag");
    }
  }

  /// What the user has to confirm, the change included.
  @visibleForTesting
  Map<BitcoinCashAddress, BitcoinCashAmount> destinations(final BitcoinCashPsbt psbt) {
    final Map<BitcoinCashAddress, BitcoinCashAmount> destMap = {};
    for (final output in psbt.recipients(accountHd)) {
      final address = output.address;
      final memo = output.memo;
      final token = output.token;
      final label = output.isChange ? ChangeLabel() : UnknownLabel();
      final BitcoinCashAddress destination;
      if (address != null && token != null) {
        destination = BitcoinCashTokenAddress(label, address, token);
      } else if (address != null) {
        destination = BitcoinCashAddress(label, address);
      } else if (memo != null && token == null) {
        destination = BitcoinCashMemo(memo);
      } else {
        throw Exception("Refusing to sign. Unknown recipient address.");
      }
      destMap[destination] = token == null
          ? BitcoinCashAmount(output.amount)
          : BitcoinCashTokenAmount(output.amount, token);
    }
    return destMap;
  }

  @override
  bool get hasAccountSupport => false;

  @override
  bool get hasAddressesSupport => true;

  @override
  final String passphrase;

  @override
  List<Address> get address => [BitcoinCashAddress(CashAddrLabel(), getCashAddress)];

  @override
  final String seed;

  @override
  Future<List<WalletSeedDetail>> seedDetails() async {
    return [
      WalletSeedDetail(
        type: WalletSeedDetailType.text,
        name: Coin.L.seed,
        value: seed,
      ),
      if (passphrase.isNotEmpty)
        WalletSeedDetail(
          type: WalletSeedDetailType.text,
          name: Coin.L.wallet_passphrase,
          value: passphrase,
        ),
      WalletSeedDetail(
        type: WalletSeedDetailType.text,
        name: "xPub",
        value: xpub,
      ),
      WalletSeedDetail(
        type: WalletSeedDetailType.qr,
        name: Coin.L.view_only_restore_qr,
        value: publicUri.toString(),
      ),
    ];
  }

  String get xpub => accountHd.publicKey.toExtended;

  Uri get publicUri => Uri(
        scheme: "bitcoincash",
        queryParameters: {
          "xpub": xpub,
          "label": p.basename(walletName),
        },
      );

  @override
  String get walletName => p.basename(_walletName);

  final String _walletName;

  @override
  CoinWalletInfo get walletInfo => BitcoinCashWalletInfo(walletName);
}
