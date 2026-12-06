import Toybox.Application.Properties;
import Toybox.Background;
import Toybox.Communications;
import Toybox.Lang;
import Toybox.System;

// Service d'arrière-plan : réveillé toutes les N minutes, il télécharge le JSON du Worker
// (via le Bluetooth du téléphone) et le renvoie à l'app avec Background.exit().
(:background)
class LacanauService extends System.ServiceDelegate {

    function initialize() {
        ServiceDelegate.initialize();
    }

    function onTemporalEvent() as Void {
        var url = Properties.getValue("DataUrl");
        if (!(url instanceof String) || url.find("REMPLACER") != null) {
            Background.exit({"err" => -10});
            return;
        }
        Communications.makeWebRequest(
            url,
            null,
            {
                :method => Communications.HTTP_REQUEST_METHOD_GET,
                :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON
            },
            method(:onReceive)
        );
    }

    function onReceive(code as Number, data as Null or ByteArray or Dictionary or String or Toybox.PersistedContent.Iterator) as Void {
        if (code == 200 && data instanceof Dictionary) {
            try {
                Background.exit(data);
            } catch (e) {
                // Réponse trop grosse pour être transmise au premier plan
                Background.exit({"err" => -2});
            }
        } else {
            Background.exit({"err" => code});
        }
    }
}
