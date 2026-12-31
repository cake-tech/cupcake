import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cupcake/coins/abstract/wallet_creation.dart';
import 'package:cupcake/coins/bitcoin_cash/wallet.dart';
import 'package:cupcake/utils/encryption/default.dart';
import 'package:cupcake/utils/types.dart';
import 'package:cupcake/coins/bitcoin_cash/coin.dart';
import 'package:cupcake/l10n/app_localizations.dart';
import 'package:path/path.dart' as p;
import 'package:bip39/bip39.dart' as bip39;

class CreateBitcoinCashWalletCreationMethod extends CreationMethod {
  CreateBitcoinCashWalletCreationMethod(
    this.L, {
    required this.walletPath,
    required this.walletPassword,
    required this.passphrase,
    required this.passphraseConfirm,
  });
  final coin = BitcoinCash();
  final AppLocalizations L;

  final String walletPath;
  final String walletPassword;
  final String passphrase;
  final String passphraseConfirm;

  @override
  Future<CreationOutcome> create() async {
    if (passphrase != passphraseConfirm) {
      throw Exception("Passphrase doesn't match");
    }
    // The default of the package never draws the byte 255
    // ignore: deprecated_member_use
    final mnemonic = bip39.generateMnemonic(strength: 128, randomBytes: _randomBytes);

    final keys = "${BitcoinCash().getPathForWallet(p.basename(walletPath))}.keys";
    final keysEncrypted =
        DefaultEncryption().encryptString("$mnemonic;$passphrase", walletPassword);
    File(keys).writeAsBytesSync(keysEncrypted);

    return CreationOutcome(
      method: CreateMethod.create,
      success: true,
      wallet: BitcoinCashWallet(
        seed: mnemonic,
        passphrase: passphrase,
        walletName: p.basename(walletPath),
      ),
    );
  }

  static Uint8List _randomBytes(final int size) {
    final random = Random.secure();
    return Uint8List.fromList(List.generate(size, (final _) => random.nextInt(256)));
  }
}
