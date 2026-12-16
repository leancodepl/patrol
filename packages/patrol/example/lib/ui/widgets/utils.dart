// package:cupertino_ui needs Flutter 3.47+, above the supported minimum.
// ignore: deprecated_member_use
import 'package:flutter/cupertino.dart';

extension ColumnPadded on Widget {
  Widget get horizontallyPadded24 =>
      Padding(padding: const EdgeInsets.symmetric(horizontal: 24), child: this);
}
