import 'package:cupcake/utils/formatter_address.dart';
import 'package:flutter/material.dart';

class Address {
  Address(this.label, this.address);
  final AddressLabel label;
  final String address;

  /// How the confirm sheet writes it.
  TextSpan get formatted => formattedAddress(address);

  @override
  String toString() {
    return address;
  }
}

abstract class AddressLabel {
  String get label;
  String get extra;
  Widget icon(final Color color);
}

class UnknownLabel implements AddressLabel {
  @override
  String get label => "";

  @override
  String get extra => "";

  @override
  Widget icon(final Color color) => SizedBox.shrink();
}
