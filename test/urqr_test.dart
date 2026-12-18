import 'dart:typed_data';

import 'package:cupcake/utils/urqr.dart';
import 'package:cupcake/views/widgets/barcode_scanner/urqr_progress.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ur/cbor_lite.dart';
import 'package:ur/ur.dart';
import 'package:ur/ur_encoder.dart';

void main() {
  final payload = Uint8List.fromList(List.generate(64, (final i) => i));
  final cbor = CBOREncoder()..encodeBytes(payload);
  final ur = UR('bytes', cbor.getBytes());

  test('fountain parts do not imply completion until the payload is decoded', () {
    final encoder = UREncoder(ur, 30);
    final parts = List.generate(7, (final _) => encoder.nextPart());
    // Sequences 2, 6 and 7 all carry fragment index 1. Three different QR
    // strings do not mean that all three original fragments are present.
    final partial = URQRData.parse([parts[1], parts[5], parts[6]]);
    final progress = URQrProgress.fromURQRData(partial);
    expect(partial.progress, lessThan(1));
    expect(partial.count, 3);
    expect(progress.receivedPartIndexes, [1]);

    // The remaining original fragments finish decoding even after more than
    // three distinct QR strings have been processed.
    final complete = URQRData.parse([...partial.inputs, parts[2], parts[0]]);
    expect(complete.progress, 1);
    expect(complete.data, payload);
    expect(complete.tag, 'bytes');
  });

  test('single-part UR is decoded without a sequence component', () {
    final complete = URQRData.parse([UREncoder.encode(ur)]);
    expect(complete.progress, 1);
    expect(complete.count, 1);
    expect(complete.data, payload);
  });

  test('out-of-order mixed fountain parts tolerate repeated frames', () {
    final encoder = UREncoder(ur, 30);
    final parts = List.generate(8, (final _) => encoder.nextPart());
    final partial = URQRData.parse([parts[7], parts[7], parts[3]]);
    expect(partial.progress, lessThan(1));
    final complete = URQRData.parse([...partial.inputs, parts[1]]);
    expect(complete.progress, 1);
    expect(complete.data, payload);
  });

  test('malformed fragments cannot complete a scan', () {
    final partial = URQRData.parse(['ur:bytes/1-2/aaa', 'ur:bytes/2-2/bbb']);
    expect(partial.progress, lessThan(1));

    final complete = URQRData.parse(['ur:crypto-psbt/1-2/aaa', UREncoder.encode(ur)]);
    expect(complete.progress, 1);
    expect(complete.data, payload);
  });
}
