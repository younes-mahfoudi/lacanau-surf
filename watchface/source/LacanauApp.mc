import Toybox.Application;
import Toybox.Application.Properties;
import Toybox.Application.Storage;
import Toybox.Background;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;
import Toybox.WatchUi;

// Passe à true quand de nouvelles données arrivent : la vue relit alors le stockage.
(:background)
var gDataDirty = true;

(:background)
class LacanauApp extends Application.AppBase {

    function initialize() {
        AppBase.initialize();
    }

    function onStart(state as Dictionary?) as Void {
    }

    function onStop(state as Dictionary?) as Void {
    }

    function getInitialView() {
        registerFetch();
        var v = new LacanauView();
        return [v, new LacanauFaceDelegate(v)];
    }

    function getServiceDelegate() {
        return [new LacanauService()];
    }

    function onSettingsChanged() as Void {
        registerFetch();
        gDataDirty = true;
        WatchUi.requestUpdate();
    }

    // Appelé au premier plan quand le service d'arrière-plan a fini (Background.exit)
    function onBackgroundData(data) as Void {
        if (data instanceof Dictionary) {
            if (data.hasKey("v")) {
                Storage.setValue("data", data);
                Storage.setValue("rx", Time.now().value());
                Storage.deleteValue("err");
            } else if (data.hasKey("err")) {
                Storage.setValue("err", data["err"]);
            }
        }
        gDataDirty = true;
        WatchUi.requestUpdate();
    }

    function registerFetch() as Void {
        var mins = Properties.getValue("RefreshMin");
        if (!(mins instanceof Number) || mins < 5) {
            mins = 30;
        }
        Background.registerForTemporalEvent(new Time.Duration(mins * 60));
    }
}

// Si la montre juge que onPartialUpdate consomme trop, on arrête le défilement en veille.
class LacanauFaceDelegate extends WatchUi.WatchFaceDelegate {
    private var _view;

    function initialize(view) {
        WatchFaceDelegate.initialize();
        _view = view;
    }

    function onPowerBudgetExceeded(powerInfo as WatchUi.WatchFacePowerInfo) as Void {
        _view.disablePartial();
    }
}
