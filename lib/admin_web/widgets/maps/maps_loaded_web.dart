import 'dart:js_interop';
import 'dart:js_interop_unsafe';

/// True once web/index.html has loaded the Maps JavaScript API.
bool googleMapsLoaded() =>
    globalContext.has('nexrideMapsLoaded') && globalContext.has('google');
