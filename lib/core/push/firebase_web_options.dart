/// Firebase web config from web/firebase_config.js (git-ignored).
/// On the phone app these return null (Android reads google-services.json).
library;

export 'firebase_web_options_stub.dart'
    if (dart.library.js_interop) 'firebase_web_options_web.dart';
