import 'dart:js_interop';

@JS('ipc')
external JSObject? get _ipc;
@JS('ipc.postMessage')
external void windowAction(String action);
@JS('nwuMaxChanged')
external set _maxListener(JSFunction callback);
bool get desktop => _ipc != null;
void observeMax(void Function(bool) callback) {
  _maxListener = callback.toJS;
}
