import 'dart:convert';
import 'dart:typed_data';

import 'package:ur/cbor_lite.dart';
import 'package:ur/ur.dart';
import 'package:ur/ur_decoder.dart';

class URQRData {
  URQRData({
    required this.tag,
    required this.str,
    required this.progress,
    required this.count,
    required this.error,
    required this.inputs,
    required this.receivedPartIndexes,
  });
  final String tag;
  final String str;
  final double progress;
  final int count;
  final String error;
  final List<String> inputs;
  final List<int> receivedPartIndexes;

  String get base64 => base64Encode(data);

  Uint8List get data {
    final ur = URDecoder();
    for (final inp in inputs) {
      ur.receivePart(inp);
    }
    final result = (ur.result as UR);
    final cbor = result.cbor;
    final cborDecoder = CBORDecoder(cbor);
    final (bytesData, len) = cborDecoder.decodeBytes();
    // final String hex =
    //     bytesData.map((final byte) => byte.toRadixString(16).padLeft(2, '0')).join(' ');
    // print(hex);
    return bytesData;
  }

  Map<String, dynamic> toJson() {
    return {
      "tag": tag,
      "str": str,
      "progress": progress,
      "count": count,
      "error": error,
      "inputs": inputs,
    };
  }

  static URQRData parse(final List<String> urqr_) {
    var decoder = URDecoder();
    final inputs = <String>[];
    for (final input in urqr_.toSet()) {
      if (decoder.receivePart(input)) {
        inputs.add(input);
      } else if (inputs.isEmpty) {
        // A rejected first frame can still set the decoder's expected type.
        decoder = URDecoder();
      }
    }

    final singlePart = decoder.isSuccess() && decoder.expectedPartCount() == null;
    return URQRData(
      tag: decoder.expectedType ?? '',
      str: inputs.map((final input) => input.split('/').last).join(),
      progress: decoder.isSuccess()
          ? 1.0
          : decoder.isFailure()
              ? 0.0
              : decoder.estimatedPercentComplete(),
      count: decoder.expectedPartCount() ?? (singlePart ? 1 : 0),
      error: decoder.resultError()?.toString() ?? '',
      inputs: inputs,
      receivedPartIndexes: singlePart ? [0] : decoder.receivedPartIndexes().toList(),
    );
  }
}
