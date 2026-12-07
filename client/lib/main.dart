// Default entry point: native v2 on Android, iOS and desktop; the PWA on web.
// Keep native-only storage and networking out of the browser dependency graph.
import 'main_native_v2.dart' if (dart.library.js_interop) 'main_alpha.dart'
    as platform;
export 'core/theme/shade_theme.dart';

void main() => platform.main();
