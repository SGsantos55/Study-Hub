import 'package:flutter/widgets.dart';

void Function()? _opener;
bool _pending = false;

void registerPendingAlertsOpener(void Function() open) {
  _opener = open;
  if (_pending) {
    _pending = false;
    WidgetsBinding.instance.addPostFrameCallback((_) => open());
  }
}

void openPendingAlerts() {
  final opener = _opener;
  if (opener == null) {
    _pending = true;
    return;
  }
  opener();
}
