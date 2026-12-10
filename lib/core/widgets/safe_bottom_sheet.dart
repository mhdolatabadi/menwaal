import 'dart:math';

import 'package:flutter/material.dart';

/// Reserves the system navigation or keyboard area once for the whole sheet.
Future<T?> showSafeBottomSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool isScrollControlled = false,
  bool enableDrag = true,
  bool? showDragHandle,
  ShapeBorder? shape,
}) => showModalBottomSheet<T>(
  context: context,
  isScrollControlled: isScrollControlled,
  useSafeArea: true,
  enableDrag: enableDrag,
  showDragHandle: showDragHandle,
  shape: shape,
  builder: (context) => Padding(
    padding: EdgeInsets.only(
      bottom: max(
        MediaQuery.viewPaddingOf(context).bottom,
        MediaQuery.viewInsetsOf(context).bottom,
      ),
    ),
    child: Builder(builder: builder),
  ),
);
