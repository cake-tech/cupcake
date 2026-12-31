import 'package:cupcake/coins/abstract/strings.dart';
import 'package:cupcake/gen/assets.gen.dart';

class BitcoinCashStrings implements CoinStrings {
  @override
  String get nameLowercase => "bitcoincash";
  @override
  String get nameCapitalized => "Bitcoin Cash";
  @override
  String get nameUppercase => "BITCOIN CASH";
  @override
  String get symbolLowercase => "bch";
  @override
  String get symbolUppercase => "BCH";
  @override
  String get nameFull => "$nameCapitalized ($symbolUppercase)";

  @override
  SvgGenImage get svg => Assets.coins.bch;
}
