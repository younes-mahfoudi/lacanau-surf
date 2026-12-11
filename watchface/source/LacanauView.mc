import Toybox.ActivityMonitor;
import Toybox.Application.Properties;
import Toybox.Application.Storage;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;
import Toybox.System;
import Toybox.Time;
import Toybox.Time.Gregorian;
import Toybox.Timer;
import Toybox.WatchUi;

// Maquette dessinée pour 208 x 208 px (Forerunner 55), mise à l'échelle sur les autres écrans.
// Trois zones, de haut en bas : cadran classique / aujourd'hui / semaine.
//
//  CADRAN        SAM 05   78%   8.4k          <- date, batterie, pas
//                   16:42                     <- heure
//  AUJOURD'HUI   1m20-1m50  16h               <- dernier report (couleur = qualité) + heure du report
//                > N 1B    14°                <- vent (vert offshore / orange onshore) + eau, du report
//               ONO 15s + O 10s   0.5/5       <- houles + note conditions du report
//            ... Spot : centrale nord - Con...  <- textes du surf report en défilement (poignet levé)
//                ──────────────
//  SEMAINE    2m ▮ ▮ ▮ ▯ ▯ ▮ ▮                <- taille max par jour (creux = confiance faible)
//                ••••• sous chaque barre      <- INDICE DE CONFIANCE 1 à 5
//                S D L M M J V
class LacanauView extends WatchUi.WatchFace {

    const DAYS = ["DIM", "LUN", "MAR", "MER", "JEU", "VEN", "SAM"];

    const C_SEA = 0x00AAFF;
    const C_OFF = 0x00FF00;
    const C_ON = 0xFFAA00;
    const C_DIM = 0xAAAAAA;
    const C_OLD = 0x555555;

    // Rose des vents en français (O = ouest)
    const DIRS = {
        "N" => 0, "NNE" => 22, "NE" => 45, "ENE" => 67, "E" => 90, "ESE" => 112, "SE" => 135, "SSE" => 157,
        "S" => 180, "SSO" => 202, "SO" => 225, "OSO" => 247, "O" => 270, "ONO" => 292, "NO" => 315, "NNO" => 337
    };

    private var _w = 208;
    private var _h = 208;
    private var _cx = 104;
    private var _round = true;
    private var _sleep = false;
    private var _burnIn = false;
    private var _data = null;
    private var _segs = [] as Array<Array>;
    private var _segsFor = null;
    private var _segsStale = false;
    private var _segsW = 0;
    private var _offset = 0;
    private var _timer = null;
    private var _lastMs = null;
    private var _partialOk = true;
    private var _marqueeOn = false;

    // Texte défilant : vitesse en px/s. La position avance avec le temps écoulé poignet levé,
    // donc elle bouge même si le minuteur est refusé (on retombe alors sur 1 rafraîchissement/s).
    const SCROLL_PX_S = 40;
    const SCROLL_MS = 150;

    function initialize() {
        WatchFace.initialize();
        var s = System.getDeviceSettings();
        if (s has :requiresBurnInProtection) {
            _burnIn = s.requiresBurnInProtection;
        }
    }

    function onLayout(dc as Graphics.Dc) as Void {
        _w = dc.getWidth();
        _h = dc.getHeight();
        _cx = _w / 2;
        _round = System.getDeviceSettings().screenShape == System.SCREEN_SHAPE_ROUND;
    }

    function onEnterSleep() as Void {
        _sleep = true;
        if (_timer != null) {
            _timer.stop();
        }
        WatchUi.requestUpdate();
    }

    function onExitSleep() as Void {
        _sleep = false;
        startScroll();
        WatchUi.requestUpdate();
    }

    function onShow() as Void {
        if (!_sleep) {
            startScroll();
        }
    }

    function onHide() as Void {
        if (_timer != null) {
            _timer.stop();
        }
        _lastMs = null;
    }

    private function startScroll() as Void {
        try {
            if (_timer == null) {
                _timer = new Timer.Timer();
            } else {
                _timer.stop();
            }
            _timer.start(method(:onScrollTick), SCROLL_MS, true);
        } catch (e) {
            _timer = null;
        }
    }

    // ------------------------------------------------------------------ dessin principal

    function onUpdate(dc as Graphics.Dc) as Void {
        if (gDataDirty) {
            var d = Storage.getValue("data");
            _data = (d instanceof Dictionary) ? d : null;
            gDataDirty = false;
        }

        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_BLACK);
        dc.clear();
        _marqueeOn = false;

        var clock = System.getClockTime();
        var now = Gregorian.info(Time.now(), Time.FORMAT_SHORT);

        // Écrans AMOLED en veille : uniquement l'heure, décalée chaque minute (anti-marquage)
        if (_sleep && _burnIn) {
            var dx = (clock.min % 5) * 4 - 8;
            dc.setColor(C_DIM, Graphics.COLOR_TRANSPARENT);
            dc.drawText(_cx + dx, _h / 2, Graphics.FONT_NUMBER_MEDIUM, timeStr(clock),
                Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            return;
        }

        drawHeader(dc, now);
        text(dc, _cx, y(48), Graphics.FONT_NUMBER_MEDIUM, timeStr(clock), Graphics.COLOR_WHITE);

        var d = _data;
        if (d == null) {
            drawNoData(dc);
            return;
        }

        var today = (d["rdd"] == now.day);
        var stale = !today || (d["ts"] != null && Time.now().value() - d["ts"] > 4 * 3600);

        drawWave(dc, d, stale);
        drawWind(dc, d, stale);
        drawSwellNote(dc, d, stale);
        drawReportText(dc, d, stale);

        // Séparation zone « aujourd'hui » / zone « semaine »
        dc.setColor(C_OLD, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(_cx - _w / 4, y(138), _cx + _w / 4, y(138));
        drawBars(dc, d, now.day);
    }

    // ------------------------------------------------------------------ blocs

    private function drawHeader(dc, now) as Void {
        var bat = System.getSystemStats().battery.toNumber();
        var s = DAYS[now.day_of_week - 1] + " " + now.day.format("%02d") + "   " + bat + "%";
        // Données pas reçues depuis plus de 3 h : on remplace les pas par l'âge de la dernière
        // mise à jour (et le code d'erreur du dernier essai), en orange.
        var tag = syncTag();
        if (tag != null) {
            drawSegments(dc, y(20), [[s, C_DIM, Graphics.FONT_XTINY], ["   " + tag, C_ON, Graphics.FONT_XTINY]], 0, null);
            return;
        }
        var info = ActivityMonitor.getInfo();
        if (info != null && info.steps != null) {
            var withSteps = s + "   " + fmtSteps(info.steps);
            if (dc.getTextWidthInPixels(withSteps, Graphics.FONT_XTINY) <= fitW(y(13), y(27))) {
                s = withSteps;
            }
        }
        text(dc, _cx, y(20), Graphics.FONT_XTINY, s, C_DIM);
    }

    // Taille des vagues du dernier report + heure du report
    private function drawWave(dc, d, stale) as Void {
        var sz = d["sz"];
        if (sz == null) {
            sz = "--";
        }
        var rh = d["rh"];
        if (rh == null) {
            rh = "";
        } else if (stale && d["rd"] != null) {
            rh = d["rd"].substring(0, 5);
        } else if (rh.length() > 3 && rh.substring(rh.length() - 3, rh.length()).equals("h00")) {
            rh = rh.substring(0, rh.length() - 2);
        }
        // Report ancien en gris clair : C_OLD (gris foncé) devient noir sur la palette 8 couleurs de la FR55
        var color = stale ? C_DIM : qColor(d["q"]);
        drawSegments(dc, y(80), [[sz, color, Graphics.FONT_SMALL], ["  " + rh, C_DIM, Graphics.FONT_XTINY]], 0, null);
    }

    // Flèche + direction/force du vent, puis température de l'eau
    private function drawWind(dc, d, stale) as Void {
        var dir = d["wd"];
        if (dir == null) {
            return;
        }
        var deg = DIRS[dir];
        var wk = d["wk"] != null ? d["wk"] : "";
        var wb = d["wb"] != null ? d["wb"] : "";
        var force = (windUnit() == 1) ? (wk + "kt") : (wb + "B");
        var col = stale ? C_DIM : windColor(deg);
        var segs = [[dir + " " + force, col, Graphics.FONT_XTINY]];
        if (d["sea"] != null) {
            segs.add(["   " + d["sea"] + "°", stale ? C_DIM : C_SEA, Graphics.FONT_XTINY]);
        }
        drawSegments(dc, y(98), segs, 14, deg);
    }

    // Houle(s) du surf report + note conditions
    private function drawSwellNote(dc, d, stale) as Void {
        var fg = stale ? C_DIM : Graphics.COLOR_WHITE;
        var segs = [] as Array<Array>;
        var s1 = d["s1"];
        if (s1 instanceof Array && s1.size() >= 3) {
            segs.add([s1[0] + " " + s1[2] + "s", fg, Graphics.FONT_XTINY]);
        }
        var s2 = d["s2"];
        if (s2 instanceof Array && s2.size() >= 3) {
            segs.add([(segs.size() > 0 ? " + " : "") + s2[0] + " " + s2[2] + "s", fg, Graphics.FONT_XTINY]);
        }
        if (d["nt"] != null) {
            segs.add([(segs.size() > 0 ? "   " : "") + d["nt"], stale ? C_DIM : C_SEA, Graphics.FONT_XTINY]);
        }
        // Si trop large, on retire la houle 2
        if (segs.size() == 3 && totalW(dc, segs) > fitW(y(106), y(120))) {
            segs = [segs[0], segs[2]] as Array<Array>;
        }
        if (segs.size() > 0) {
            drawSegments(dc, y(113), segs, 0, null);
        }
    }

    // Histogramme 7 jours : hauteur = taille max (8h-17h), couleur = note.
    // Sous chaque barre : jauge de 5 points = INDICE DE CONFIANCE (1 à 5) de la prévision LSI/FSI.
    // Barre creuse en plus quand la confiance est faible (<= 2).
    private function drawBars(dc, d, todayDay) as Void {
        var dy = d["dy"];
        if (!(dy instanceof Array) || dy.size() == 0) {
            return;
        }
        // Données anciennes : on saute les jours déjà passés, la semaine commence toujours à aujourd'hui
        var first = 0;
        for (var i = 0; i < dy.size(); i++) {
            if (dy[i][0] == todayDay) {
                first = i;
                break;
            }
        }
        if (first > 0) {
            dy = dy.slice(first, null);
        }
        var n = dy.size() > 7 ? 7 : dy.size();
        var bw = 12 * _w / 208;
        var gap = 5 * _w / 208;
        var total = n * bw + (n - 1) * gap;
        var x0 = _cx - total / 2;
        var top = y(143);
        var base = y(164);
        var hMax = base - top;
        var pipY = base + y(3);

        var scale = 200;
        for (var i = 0; i < n; i++) {
            if (dy[i][3] > scale) {
                scale = dy[i][3];
            }
        }

        for (var i = 0; i < n; i++) {
            var e = dy[i];
            var x = x0 + i * (bw + gap);
            var bh = e[3] * hMax / scale;
            if (bh < 2) {
                bh = 2;
            }
            dc.setColor(qColor(e[5]), Graphics.COLOR_TRANSPARENT);
            if (e[4] != null && e[4] <= 2) {
                dc.drawRectangle(x, base - bh, bw, bh);
            } else {
                dc.fillRectangle(x, base - bh, bw, bh);
            }
            drawConfidence(dc, x, pipY, bw, e[4]);
            // C_OLD (gris fonce) tombe sur le noir dans la palette 8 couleurs de la FR55 : C_DIM reste lisible.
            text(dc, x + bw / 2, y(180), Graphics.FONT_XTINY, e[1],
                e[0] == todayDay ? Graphics.COLOR_WHITE : C_DIM);
        }

        // Échelle : taille max de la semaine, à gauche des barres
        dc.setColor(C_DIM, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x0 - 3, top + y(8), Graphics.FONT_XTINY, fmtCm(scale),
            Graphics.TEXT_JUSTIFY_RIGHT | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // Jauge de confiance : 5 points sur une largeur w, les « conf » premiers allumés.
    // Couleur : blanc (4-5), jaune (3), orange (1-2). Points éteints en gris foncé.
    private function drawConfidence(dc, x, yTop, w, conf) as Void {
        if (conf == null) {
            return;
        }
        var pw = (w - 4) / 5;
        if (pw < 2) {
            pw = 2;
        }
        var ph = pw + 1;
        var on = conf >= 4 ? Graphics.COLOR_WHITE : (conf == 3 ? 0xFFFF00 : C_ON);
        for (var k = 0; k < 5; k++) {
            dc.setColor(k < conf ? on : C_OLD, Graphics.COLOR_TRANSPARENT);
            dc.fillRectangle(x + k * (pw + 1), yTop, pw, ph);
        }
    }

    // Dernière ligne de la zone « aujourd'hui » : les textes du surf report à la suite, en texte défilant
    // (résumé, niveau, plan d'eau, commentaire, spot, conseil, évolution).
    // Le défilement n'a lieu que poignet levé (mode haute puissance, ~10 s) : la montre n'autorise
    // pas d'animation en veille. La position est conservée d'un réveil à l'autre.
    private function drawReportText(dc, d, stale) as Void {
        _marqueeOn = false;
        if (_segsFor != d || _segsStale != stale) {
            _segs = buildSegs(dc, d, stale);
            _segsFor = d;
            _segsStale = stale;
            _segsW = 0;
            for (var k = 0; k < _segs.size(); k++) {
                _segsW += _segs[k][2];
            }
            _offset = 0;
        }
        if (_segs.size() == 0) {
            return;
        }
        _marqueeOn = true;
        drawMarquee(dc, false);
    }

    // Veille : la montre appelle onPartialUpdate chaque seconde. On ne redessine que la ligne défilante
    // (zone restreinte par setClip), ce qui reste dans le budget d'énergie imposé par Garmin.
    function onPartialUpdate(dc as Graphics.Dc) as Void {
        if (_partialOk && _marqueeOn) {
            drawMarquee(dc, true);
        }
    }

    function disablePartial() as Void {
        _partialOk = false;
    }

    private function drawMarquee(dc, clear) as Void {
        if (_segs.size() == 0 || _segsW <= 0) {
            return;
        }
        var maxW = fitW(y(121), y(135));
        var left = _cx - maxW / 2;
        var yc = y(128);
        // Bande réservée à la ligne : de mi-chemin avec la ligne houle/note (y 113) jusqu'au trait (y 138).
        // La hauteur de police (marges comprises) déborderait sur la ligne du dessus.
        var bandTop = (y(113) + yc) / 2 + 1;
        var bandH = y(137) - bandTop;
        // Avance selon le temps écoulé (poignet levé : ~7 images/s ; veille : 1 image/s).
        // Un trou de plus de 5 s (veille sans mise à jour partielle) ne fait pas sauter le texte.
        var nowMs = System.getTimer();
        if (_lastMs != null && nowMs - _lastMs > 0 && nowMs - _lastMs <= 5000) {
            _offset += (nowMs - _lastMs) * SCROLL_PX_S / 1000;
        }
        _lastMs = nowMs;
        if (_offset >= _segsW) {
            _offset = _offset % _segsW;
        }
        dc.setClip(left, bandTop, maxW, bandH);
        if (clear) {
            dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_BLACK);
            dc.fillRectangle(left, bandTop, maxW, bandH);
        }
        // Deux passes pour boucler sans trou : le début du texte suit la fin
        var x = left - _offset;
        for (var pass = 0; pass < 2 && x < left + maxW; pass++) {
            for (var k = 0; k < _segs.size(); k++) {
                var w = _segs[k][2];
                if (x + w > left && x < left + maxW) {
                    dc.setColor(_segs[k][1], Graphics.COLOR_TRANSPARENT);
                    dc.drawText(x, yc, Graphics.FONT_XTINY, _segs[k][0], Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
                }
                x += w;
            }
        }
        dc.clearClip();
    }

    // [texte, couleur, largeur px] pour chaque rubrique, séparateur compris
    private function buildSegs(dc, d, stale) as Array<Array> {
        var items = [
            ["rs", "", Graphics.COLOR_WHITE],
            ["lv", "Pour ", Graphics.COLOR_WHITE],
            ["pe", "Plan d'eau ", Graphics.COLOR_WHITE],
            ["cm", "", Graphics.COLOR_WHITE],
            ["sp", "Spot : ", C_SEA],
            ["tp", "Conseil : ", 0xFFFF00],
            ["ev", "Evolution : ", C_OFF]
        ];
        var segs = [] as Array<Array>;
        for (var k = 0; k < items.size(); k++) {
            var v = d[items[k][0]];
            if (v == null) {
                continue;
            }
            var t = items[k][1] + v + "   -   ";
            segs.add([t, stale ? C_DIM : items[k][2], dc.getTextWidthInPixels(t, Graphics.FONT_XTINY)]);
        }
        return segs;
    }

    function onScrollTick() as Void {
        WatchUi.requestUpdate();
    }

    // "MAJ 2j E-104" si la dernière réception date de plus de 3 h, sinon null
    private function syncTag() {
        var rx = Storage.getValue("rx");
        if (!(rx instanceof Number) || _data == null) {
            return null;
        }
        var age = Time.now().value() - rx;
        if (age < 3 * 3600) {
            return null;
        }
        var t = "MAJ " + (age < 86400 ? (age / 3600) + "h" : (age / 86400) + "j");
        var err = Storage.getValue("err");
        if (err != null) {
            t += " E" + err;
        }
        return t;
    }

    private function drawNoData(dc) as Void {
        var err = Storage.getValue("err");
        var msg = "En attente des donnees";
        if (err == -10) {
            msg = "URL a configurer";
        } else if (err == -104) {
            msg = "Telephone deconnecte";
        } else if (err != null) {
            msg = "Erreur " + err;
        }
        text(dc, _cx, y(110), Graphics.FONT_XTINY, "LACANAU SURF", C_SEA);
        text(dc, _cx, y(132), Graphics.FONT_XTINY, msg, C_DIM);
    }

    // ------------------------------------------------------------------ logique

    // Côte de Lacanau orientée plein ouest : vent d'est = offshore, vent d'ouest = onshore
    private function windColor(deg) {
        if (deg == null) {
            return Graphics.COLOR_WHITE;
        }
        if (deg >= 45 && deg <= 135) {
            return C_OFF;
        }
        if (deg >= 225 && deg <= 315) {
            return C_ON;
        }
        return Graphics.COLOR_WHITE;
    }

    // 1 = médiocre, 2 = bon, 3 = très bon
    private function qColor(q) {
        if (q == 1) {
            return C_ON;
        }
        if (q == 2) {
            return C_OFF;
        }
        if (q != null && q >= 3) {
            return 0x00FFFF;
        }
        return Graphics.COLOR_WHITE;
    }

    private function windUnit() {
        var u = Properties.getValue("WindUnit");
        return (u instanceof Number) ? u : 0;
    }

    // ------------------------------------------------------------------ utilitaires de dessin

    private function y(v) {
        return v * _h / 208;
    }

    private function text(dc, x, yc, font, str, color) as Void {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x, yc, font, str, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // Largeur utilisable entre yTop et yBot sur un écran rond
    private function fitW(yTop, yBot) {
        if (!_round) {
            return _w - 8;
        }
        var r = _w / 2.0;
        var a = (yTop - r).abs();
        var b = (yBot - r).abs();
        var dy = a > b ? a : b;
        if (dy >= r) {
            return 0;
        }
        return (2 * Math.sqrt(r * r - dy * dy)).toNumber() - 8;
    }

    private function totalW(dc, segs) {
        var w = 0;
        for (var i = 0; i < segs.size(); i++) {
            w += dc.getTextWidthInPixels(segs[i][0], segs[i][2]);
        }
        return w;
    }

    // Dessine des morceaux de texte de couleurs/polices différentes, centrés sur une ligne.
    // arrowW > 0 : place une flèche de vent (direction d'où vient le vent = arrowDeg) devant.
    private function drawSegments(dc, yc, segs, arrowW, arrowDeg) as Void {
        var total = totalW(dc, segs) + arrowW;
        var x = _cx - total / 2;
        if (arrowW > 0 && arrowDeg != null) {
            dc.setColor(segs[0][1], Graphics.COLOR_TRANSPARENT);
            drawArrow(dc, x + arrowW / 2 - 2, yc, 6, arrowDeg);
        }
        x += arrowW;
        for (var i = 0; i < segs.size(); i++) {
            dc.setColor(segs[i][1], Graphics.COLOR_TRANSPARENT);
            dc.drawText(x, yc, segs[i][2], segs[i][0], Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
            x += dc.getTextWidthInPixels(segs[i][0], segs[i][2]);
        }
    }

    // Flèche qui pointe vers où souffle le vent (fromDeg + 180)
    private function drawArrow(dc, cx, cy, r, fromDeg) as Void {
        var a = Math.toRadians(fromDeg + 180);
        var vx = Math.sin(a);
        var vy = -Math.cos(a);
        var px = -vy;
        var py = vx;
        dc.fillPolygon([
            [(cx + vx * r).toNumber(), (cy + vy * r).toNumber()],
            [(cx - vx * r * 0.7 + px * r * 0.7).toNumber(), (cy - vy * r * 0.7 + py * r * 0.7).toNumber()],
            [(cx - vx * r * 0.2).toNumber(), (cy - vy * r * 0.2).toNumber()],
            [(cx - vx * r * 0.7 - px * r * 0.7).toNumber(), (cy - vy * r * 0.7 - py * r * 0.7).toNumber()]
        ]);
    }

    // ------------------------------------------------------------------ formats

    private function timeStr(clock) {
        var h = clock.hour;
        if (!System.getDeviceSettings().is24Hour) {
            h = h % 12;
            if (h == 0) {
                h = 12;
            }
        }
        return h.format("%02d") + ":" + clock.min.format("%02d");
    }

    private function fmtMin(m) {
        return (m / 60).format("%d") + "h" + (m % 60).format("%02d");
    }

    private function fmtCm(cm) {
        if (cm >= 100) {
            var r = cm % 100;
            return (cm / 100).toString() + "m" + (r == 0 ? "" : r.format("%02d"));
        }
        return cm.toString() + "cm";
    }

    private function fmtSteps(n) {
        if (n >= 1000) {
            return (n / 1000.0).format("%.1f") + "k";
        }
        return n.toString();
    }
}
