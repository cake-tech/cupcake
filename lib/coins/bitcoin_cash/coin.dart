import 'dart:async';
import 'dart:io';

import 'package:cupcake/coins/abstract/coin.dart';
import 'package:cupcake/coins/abstract/strings.dart';
import 'package:cupcake/coins/abstract/wallet.dart';
import 'package:cupcake/coins/abstract/wallet_creation.dart';
import 'package:cupcake/coins/abstract/wallet_info.dart';
import 'package:cupcake/coins/bitcoin_cash/creation/common.dart';
import 'package:cupcake/coins/bitcoin_cash/strings.dart';
import 'package:cupcake/coins/bitcoin_cash/wallet.dart';
import 'package:cupcake/coins/bitcoin_cash/wallet_info.dart';
import 'package:cupcake/l10n/app_localizations.dart';
import 'package:cupcake/utils/encryption/default.dart';
import 'package:cupcake/utils/filesystem.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

class BitcoinCash implements Coin {
  BitcoinCash();
  @override
  String get uriScheme => 'bitcoincash';

  @override
  bool get isEnabled => true;

  @override
  CoinStrings get strings => BitcoinCashStrings();

  static final baseDir = Directory(p.join(baseStoragePath, BitcoinCashStrings().symbolLowercase));

  @override
  Future<List<CoinWalletInfo>> get coinWallets {
    if (!baseDir.existsSync()) {
      baseDir.createSync(recursive: true);
    }
    final List<CoinWalletInfo> retWallets = [];
    final list = baseDir.listSync(recursive: true, followLinks: true);
    for (final element in list) {
      if (!element.absolute.path.endsWith(".keys")) continue;
      retWallets.add(BitcoinCashWalletInfo(element.absolute.path));
    }
    return Future.value(retWallets);
  }

  @override
  String getPathForWallet(final String walletName) {
    if (!baseDir.existsSync()) {
      baseDir.createSync(recursive: true);
    }

    // Prevent user from slipping outside allowed directory
    final String walletPath = p.normalize(p.join(baseDir.path, walletName));
    if (!p.isWithin(baseDir.path, walletPath)) {
      throw Exception(Coin.L.error_illegal_wallet_name(walletName));
    }
    return walletPath;
  }

  @override
  Future<CoinWallet> openWallet(
    final CoinWalletInfo walletInfo, {
    required final String password,
  }) async {
    final encrypted = File("${walletInfo.walletName}.keys").readAsBytesSync();
    final data = DefaultEncryption().decryptString(encrypted, password);
    final mnemonic = data.split(";")[0];
    final passphrase = data.contains(";") ? data.substring(data.indexOf(";") + 1) : "";
    return BitcoinCashWallet(
      seed: mnemonic,
      passphrase: passphrase,
      walletName: walletInfo.walletName,
    );
  }

  @override
  Coins get type => Coins.bitcoinCash;

  @override
  bool isSeedSomewhatLegit(final String seed) {
    final length = seed.split(" ").length;
    return [12, 18, 24].contains(length);
  }

  @override
  WalletCreation creationMethod(final AppLocalizations L) => BitcoinCashWalletCreation(L);

  @override
  Map<String, Function(BuildContext context, CoinWallet wallet)> debugOptions = {};
}
