import 'package:cupcake/coins/abstract/address.dart';
import 'package:flutter/material.dart';

class BitcoinCashAddress extends Address {
  BitcoinCashAddress(super.label, super.address);
}

/// The text of an OP_RETURN output, which is shown as it is and not in groups of letters.
class BitcoinCashMemo extends BitcoinCashAddress {
  BitcoinCashMemo(final String memo) : super(OpReturnLabel(), memo);

  @override
  TextSpan get formatted => TextSpan(text: address);
}

class CashAddrLabel implements AddressLabel {
  @override
  Widget icon(final Color color) => Icon(
        Icons.currency_bitcoin,
        color: color,
      );

  @override
  String get extra => "";

  @override
  String get label => "CashAddr";
}

/// An output of the transaction that comes back to this wallet.
class ChangeLabel extends UnknownLabel {
  @override
  String get label => "Change";
}

class OpReturnLabel extends UnknownLabel {
  @override
  String get label => "OP_RETURN";
}
