import Toybox.Application;
import Toybox.Application.Properties;
import Toybox.Background;
import Toybox.Communications;
import Toybox.Lang;
import Toybox.System;

//! Calls the relay's /api/usage. Used by both the background service and the open app.
//! The callback always gets a Dictionary: the relay response, or {"ok"=>false,"err"=>...}.
(:background)
class UsageFetcher {
    private var _callback as Method(data as Dictionary) as Void;

    function initialize(callback as Method(data as Dictionary) as Void) {
        _callback = callback;
    }

    function start() as Void {
        var url = Properties.getValue("relayUrl");
        var key = Properties.getValue("relayKey");
        if (!(url instanceof String) || (url as String).length() == 0
            || !(key instanceof String) || (key as String).length() == 0) {
            _callback.invoke({"ok" => false, "err" => "setup"});
            return;
        }
        var base = url as String;
        if (base.substring(base.length() - 1, base.length()).equals("/")) {
            base = base.substring(0, base.length() - 1);
        }
        Communications.makeWebRequest(
            base + "/api/usage",
            null,
            {
                :method => Communications.HTTP_REQUEST_METHOD_GET,
                :headers => {"X-Relay-Key" => key},
                :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON
            },
            method(:onResponse)
        );
    }

    function onResponse(code as Number, data as Dictionary or String or Null) as Void {
        if (code == 200 && data instanceof Dictionary) {
            _callback.invoke(data as Dictionary);
        } else if (code == 401) {
            _callback.invoke({"ok" => false, "err" => "key"});
        } else if (code == -1001) {  // SECURE_CONNECTION_REQUIRED
            _callback.invoke({"ok" => false, "err" => "https"});
        } else if (code == -104) {   // BLE_CONNECTION_UNAVAILABLE
            _callback.invoke({"ok" => false, "err" => "phone"});
        } else if (data instanceof Dictionary && (data as Dictionary)["err"] != null) {
            _callback.invoke({"ok" => false, "err" => (data as Dictionary)["err"]});
        } else {
            _callback.invoke({"ok" => false, "err" => "net " + code});
        }
    }
}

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
