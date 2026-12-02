import Toybox.Background;
import Toybox.Lang;
import Toybox.System;

(:background)
class UsageServiceDelegate extends System.ServiceDelegate {
    private var _fetcher as UsageFetcher?;

    function initialize() {
        ServiceDelegate.initialize();
    }

    function onTemporalEvent() as Void {
        _fetcher = new UsageFetcher(method(:onData));
        (_fetcher as UsageFetcher).start();
    }

    function onData(data as Dictionary) as Void {
        Background.exit(data);
    }
}
