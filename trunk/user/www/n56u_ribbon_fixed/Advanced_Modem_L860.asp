<!DOCTYPE html>
<html>
<head>
<title><#Web_Title#> - <#menu5_4_6#></title>
<meta http-equiv="Content-Type" content="text/html; charset=utf-8">
<meta http-equiv="Pragma" content="no-cache">
<meta http-equiv="Expires" content="-1">

<link rel="shortcut icon" href="images/favicon.ico">
<link rel="icon" href="images/favicon.png">
<link rel="stylesheet" type="text/css" href="/bootstrap/css/bootstrap.min.css">
<link rel="stylesheet" type="text/css" href="/bootstrap/css/main.css">

<script type="text/javascript" src="/jquery.js"></script>
<script type="text/javascript" src="/bootstrap/js/bootstrap.min.js"></script>
<script type="text/javascript" src="/state.js"></script>
<script type="text/javascript" src="/general.js"></script>
<script type="text/javascript" src="/popup.js"></script>
<style type="text/css">
.l860-grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(155px, 1fr)); gap: 12px; margin-bottom: 16px; }
.l860-card { background: #f8fafc; border: 1px solid #e2e8f0; border-radius: 10px; padding: 14px 16px; transition: border-color 0.15s ease, box-shadow 0.15s ease; }
.l860-card:hover { border-color: #cbd5e1; box-shadow: 0 2px 6px rgba(15, 23, 42, 0.05); }
.l860-card-title { font-size: 11px; font-weight: 700; color: #64748b; text-transform: uppercase; letter-spacing: 0.06em; }
.l860-card-val { font-size: 24px; font-weight: 700; margin: 6px 0 8px; color: #1e293b; letter-spacing: -0.02em; }
.l860-card-unit { font-size: 12px; font-weight: 500; color: #64748b; margin-left: 3px; }
.l860-bar-bg { width: 100%; height: 7px; background: #e2e8f0; border-radius: 999px; overflow: hidden; margin-bottom: 8px; }
.l860-bar-fill { height: 100%; width: 0%; border-radius: 999px; transition: width 0.35s ease, background-color 0.35s ease; }
.l860-badge { display: inline-block; padding: 2px 9px; border-radius: 999px; font-size: 11px; font-weight: 600; color: #fff; }
.q-excellent { background-color: #16a34a; }
.q-good { background-color: #22c55e; }
.q-fair { background-color: #f59e0b; }
.q-poor { background-color: #ef4444; }
.q-na { background-color: #94a3b8; }
.l860-toolbar { display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: 10px; margin-bottom: 16px; padding: 10px 14px; background: #f8fafc; border: 1px solid #e2e8f0; border-radius: 10px; }
.l860-status-pill { display: inline-flex; align-items: center; padding: 4px 12px; border-radius: 999px; font-size: 12px; font-weight: 600; color: #fff; }
.l860-ca-badge { display: inline-block; padding: 2px 9px; border-radius: 6px; font-weight: 600; background: #0097dc; color: #fff; font-size: 11.5px; margin-left: 8px; }
.l860-muted { color: #64748b; font-size: 12px; }
</style>
<script>
var $j = jQuery.noConflict();
var pollTimer = null;
var isPaused = false;
var inFlight = false;
var pollIntervalMs = 3000;

var L_TXT = {
	connected: "<#L860_Status_Connected#>",
	no_modem: "<#L860_Status_NoModem#>",
	no_response: "<#L860_Status_NoResponse#>",
	no_signal: "<#L860_Status_NoSignal#>",
	busy: "<#L860_Status_Busy#>",
	paused: "<#L860_Status_Paused#>",
	error: "<#L860_Status_Error#>",
	pause: "<#L860_Btn_Pause#>",
	resume: "<#L860_Btn_Resume#>",
	excellent: "<#L860_Qual_Excellent#>",
	good: "<#L860_Qual_Good#>",
	fair: "<#L860_Qual_Fair#>",
	poor: "<#L860_Qual_Poor#>",
	na: "—"
};

function initial(){
	show_banner(1);
	show_menu(5, 6, 6);
	show_footer();
	document.addEventListener("visibilitychange", function(){
		if (document.hidden) {
			stopPolling();
		} else if (!isPaused) {
			fetchMetrics();
			startPolling();
		}
	});
	fetchMetrics();
	startPolling();
}

function startPolling(){
	stopPolling();
	if (isPaused || document.hidden) return;
	pollTimer = setInterval(fetchMetrics, pollIntervalMs);
}

function stopPolling(){
	if (pollTimer) {
		clearInterval(pollTimer);
		pollTimer = null;
	}
}

function togglePause(){
	isPaused = !isPaused;
	var btn = document.getElementById("btn_pause");
	btn.innerHTML = isPaused ? L_TXT.resume : L_TXT.pause;
	if (isPaused) {
		stopPolling();
		setStatusPill(L_TXT.paused, "q-na");
	} else {
		fetchMetrics();
		startPolling();
	}
}

function changeInterval(){
	var sel = document.getElementById("poll_interval");
	pollIntervalMs = parseInt(sel.value, 10) || 3000;
	if (!isPaused) startPolling();
}

function setStatusPill(text, cls){
	var el = document.getElementById("l860_status_pill");
	el.className = "l860-status-pill " + cls;
	el.innerHTML = text;
}

function evalMetric(valStr, minVal, maxVal, tExc, tGood, tFair){
	var v = parseFloat(valStr);
	if (isNaN(v)) return { pct: 0, cls: "q-na", label: L_TXT.na, text: "—" };
	var pct = Math.round((v - minVal) * 100 / (maxVal - minVal));
	if (pct < 5) pct = 5;
	if (pct > 100) pct = 100;
	var cls = "q-poor", label = L_TXT.poor;
	if (v >= tExc) { cls = "q-excellent"; label = L_TXT.excellent; }
	else if (v >= tGood) { cls = "q-good"; label = L_TXT.good; }
	else if (v >= tFair) { cls = "q-fair"; label = L_TXT.fair; }
	return { pct: pct, cls: cls, label: label, text: valStr };
}

function renderCard(prefix, valStr, unit, minVal, maxVal, tExc, tGood, tFair){
	var m = evalMetric(valStr, minVal, maxVal, tExc, tGood, tFair);
	document.getElementById(prefix + "_val").innerHTML = m.text + (m.text !== "—" ? '<span class="l860-card-unit">' + unit + '</span>' : '');
	var bar = document.getElementById(prefix + "_bar");
	bar.style.width = m.pct + "%";
	bar.className = "l860-bar-fill " + m.cls;
	var bdg = document.getElementById(prefix + "_badge");
	bdg.className = "l860-badge " + m.cls;
	bdg.innerHTML = m.label;
}

function escHtml(s){
	if (s === null || s === undefined || s === "") return "—";
	return String(s).replace(/&/g,"&amp;").replace(/</g,"&lt;").replace(/>/g,"&gt;");
}

function renderData(d){
	var alertBox = document.getElementById("l860_alert");
	var now = new Date();
	var ts = ("0"+now.getHours()).slice(-2) + ":" + ("0"+now.getMinutes()).slice(-2) + ":" + ("0"+now.getSeconds()).slice(-2);
	document.getElementById("l860_updated").innerHTML = ts;

	if (!d || !d.ok) {
		var st = (d && d.status) ? d.status : "error";
		var msg = L_TXT[st] || (d && d.error) || L_TXT.error;
		setStatusPill(msg, st === "busy" ? "q-fair" : "q-poor");
		alertBox.style.display = "";
		alertBox.innerHTML = escHtml(msg) + (d && d.port ? " (" + escHtml(d.port) + ")" : "");
		if (st === "no_modem") {
			renderCard("rsrp", "", "dBm", -130, -70, -85, -95, -105);
			renderCard("rsrq", "", "dB", -20, -3, -8, -11, -15);
			renderCard("sinr", "", "dB", -5, 30, 20, 13, 5);
			renderCard("rssi", "", "dBm", -110, -50, -65, -75, -85);
		}
		return;
	}

	alertBox.style.display = "none";
	setStatusPill(d.status === "no_signal" ? L_TXT.no_signal : L_TXT.connected, d.status === "no_signal" ? "q-fair" : "q-excellent");

	renderCard("rsrp", d.rsrp, "dBm", -130, -70, -85, -95, -105);
	renderCard("rsrq", d.rsrq, "dB", -20, -3, -8, -11, -15);
	renderCard("sinr", d.sinr, "dB", -5, 30, 20, 13, 5);
	renderCard("rssi", d.rssi, "dBm", -110, -50, -65, -75, -85);

	document.getElementById("v_operator").innerHTML = escHtml(d.operator) + ((d.mcc || d.mnc) ? ' <span class="l860-muted">(' + escHtml(d.mcc) + '-' + escHtml(d.mnc) + ')</span>' : '');
	document.getElementById("v_nettype").innerHTML = escHtml(d.network_type) + (d.ca_label ? '<span class="l860-ca-badge">' + escHtml(d.ca_label) + '</span>' : '');
	document.getElementById("v_band").innerHTML = escHtml(d.band);
	var bwStr = d.bandwidth_mhz ? (escHtml(d.bandwidth_mhz) + " MHz") : "—";
	if (d.total_bw_mhz && d.ca_count > 1) bwStr += " (" + "<#L860_TotalBW#>: " + escHtml(d.total_bw_mhz) + " MHz)";
	document.getElementById("v_bw").innerHTML = bwStr;
	document.getElementById("v_earfcn").innerHTML = escHtml(d.earfcn);
	document.getElementById("v_pci").innerHTML = escHtml(d.pci);
	var cellStr = escHtml(d.cell_id);
	if (d.enb_id) cellStr += ' <span class="l860-muted">(eNB ' + escHtml(d.enb_id) + ' / #' + escHtml(d.sector_id) + ')</span>';
	document.getElementById("v_cell").innerHTML = cellStr;
	document.getElementById("v_tac").innerHTML = escHtml(d.tac);
	document.getElementById("v_model").innerHTML = escHtml(d.model) + (d.firmware ? ' <span class="l860-muted">(' + escHtml(d.firmware) + ')</span>' : '');
	document.getElementById("v_ifip").innerHTML = escHtml(d.ip) + ' <span class="l860-muted">(' + escHtml(d.ifname) + ' / ' + escHtml(d.port) + ')</span>';

	var tbody = document.getElementById("ca_tbody");
	var rows = "";
	if (d.carriers && d.carriers.length > 0) {
		for (var i = 0; i < d.carriers.length; i++) {
			var c = d.carriers[i];
			rows += "<tr>"
				+ "<td><b>" + escHtml(c.role) + "</b></td>"
				+ "<td>" + escHtml(c.band) + "</td>"
				+ "<td>" + (c.bw_mhz ? escHtml(c.bw_mhz) + " MHz" : "—") + "</td>"
				+ "<td>" + escHtml(c.earfcn) + "</td>"
				+ "<td>" + escHtml(c.pci) + "</td>"
				+ "<td>" + (c.rsrp ? escHtml(c.rsrp) + " dBm" : "—") + "</td>"
				+ "<td>" + (c.rsrq ? escHtml(c.rsrq) + " dB" : "—") + "</td>"
				+ "<td>" + (c.sinr ? escHtml(c.sinr) + " dB" : "—") + "</td>"
				+ "</tr>";
		}
	} else {
		rows = '<tr><td colspan="8" style="text-align:center;color:#777;">—</td></tr>';
	}
	tbody.innerHTML = rows;
}

function fetchMetrics(){
	if (inFlight) return;
	inFlight = true;
	$j.ajax({
		url: "/l860_metrics_json.asp?_=" + (new Date()).getTime(),
		dataType: "json",
		cache: false,
		timeout: 5500,
		success: function(data){
			inFlight = false;
			renderData(data);
		},
		error: function(){
			inFlight = false;
			renderData({ ok: false, status: "error" });
		}
	});
}
</script>
</head>
<body onload="initial();" onunload="stopPolling();">
<div class="wrapper">
    <div class="container-fluid" style="padding-right: 0px">
        <div class="row-fluid">
            <div class="span3"><center><div id="logo"></div></center></div>
            <div class="span9">
                <div id="TopBanner"></div>
            </div>
        </div>
    </div>

    <div id="Loading" class="popup_bg"></div>
    <iframe name="hidden_frame" id="hidden_frame" src="" width="0" height="0" frameborder="0"></iframe>

    <div class="container-fluid">
        <div class="row-fluid">
            <div class="span3">
                <div class="well sidebar-nav side_nav" style="padding: 0px;">
                    <ul id="mainMenu" class="clearfix"></ul>
                    <ul class="clearfix">
                        <li>
                            <div id="subMenu" class="accordion"></div>
                        </li>
                    </ul>
                </div>
            </div>

            <div class="span9">
                <div class="box well grad_colour_dark_blue">
                    <h2 class="box_head round_top"><#menu5_4#> - <#menu5_4_6#></h2>
                    <div class="round_bottom">
                        <div class="row-fluid">
                            <div id="tabMenu" class="submenuBlock"></div>
                            <div class="alert alert-info" style="margin: 10px;"><#L860_Metrics_Desc#></div>

                            <div style="padding: 0 10px 10px 10px;">
                                <div class="l860-toolbar">
                                    <div>
                                        <span id="l860_status_pill" class="l860-status-pill q-na">...</span>
                                        <span class="l860-muted" style="margin-left:8px;"><#L860_Updated#>: <b id="l860_updated">—</b></span>
                                    </div>
                                    <div>
                                        <select id="poll_interval" class="input-small" style="margin:0 6px 0 0;width:85px;" onchange="changeInterval();">
                                            <option value="2000">2 s</option>
                                            <option value="3000" selected>3 s</option>
                                            <option value="5000">5 s</option>
                                        </select>
                                        <button type="button" id="btn_pause" class="btn btn-small" onclick="togglePause();"><#L860_Btn_Pause#></button>
                                        <button type="button" class="btn btn-small btn-primary" onclick="fetchMetrics();"><#L860_Btn_Refresh#></button>
                                    </div>
                                </div>

                                <div id="l860_alert" class="alert alert-warning" style="display:none;margin-bottom:12px;"></div>

                                <div class="l860-grid">
                                    <div class="l860-card">
                                        <div class="l860-card-title">RSRP</div>
                                        <div class="l860-card-val" id="rsrp_val">—</div>
                                        <div class="l860-bar-bg"><div class="l860-bar-fill q-na" id="rsrp_bar"></div></div>
                                        <span class="l860-badge q-na" id="rsrp_badge">—</span>
                                    </div>
                                    <div class="l860-card">
                                        <div class="l860-card-title">RSRQ</div>
                                        <div class="l860-card-val" id="rsrq_val">—</div>
                                        <div class="l860-bar-bg"><div class="l860-bar-fill q-na" id="rsrq_bar"></div></div>
                                        <span class="l860-badge q-na" id="rsrq_badge">—</span>
                                    </div>
                                    <div class="l860-card">
                                        <div class="l860-card-title">SINR</div>
                                        <div class="l860-card-val" id="sinr_val">—</div>
                                        <div class="l860-bar-bg"><div class="l860-bar-fill q-na" id="sinr_bar"></div></div>
                                        <span class="l860-badge q-na" id="sinr_badge">—</span>
                                    </div>
                                    <div class="l860-card">
                                        <div class="l860-card-title">RSSI</div>
                                        <div class="l860-card-val" id="rssi_val">—</div>
                                        <div class="l860-bar-bg"><div class="l860-bar-fill q-na" id="rssi_bar"></div></div>
                                        <span class="l860-badge q-na" id="rssi_badge">—</span>
                                    </div>
                                </div>

                                <table class="table table-bordered table-condensed" style="margin-bottom:14px;">
                                    <tr><th colspan="4" style="background-color:#E3E3E3;"><#L860_Sec_CellInfo#></th></tr>
                                    <tr>
                                        <th width="22%"><#L860_Operator#></th><td width="28%" id="v_operator">—</td>
                                        <th width="22%"><#L860_NetType#></th><td width="28%" id="v_nettype">—</td>
                                    </tr>
                                    <tr>
                                        <th><#L860_Band#></th><td id="v_band">—</td>
                                        <th><#L860_Bandwidth#></th><td id="v_bw">—</td>
                                    </tr>
                                    <tr>
                                        <th>EARFCN</th><td id="v_earfcn">—</td>
                                        <th>PCI</th><td id="v_pci">—</td>
                                    </tr>
                                    <tr>
                                        <th><#L860_CellID#></th><td id="v_cell">—</td>
                                        <th>TAC</th><td id="v_tac">—</td>
                                    </tr>
                                    <tr>
                                        <th><#L860_ModemModel#></th><td id="v_model">—</td>
                                        <th><#L860_WanIfIp#></th><td id="v_ifip">—</td>
                                    </tr>
                                </table>

                                <table class="table table-bordered table-striped table-condensed" style="margin-bottom:6px;">
                                    <thead>
                                        <tr><th colspan="8" style="background-color:#E3E3E3;"><#L860_Sec_CA#></th></tr>
                                        <tr>
                                            <th><#L860_CA_Role#></th>
                                            <th><#L860_Band#></th>
                                            <th><#L860_Bandwidth#></th>
                                            <th>EARFCN</th>
                                            <th>PCI</th>
                                            <th>RSRP</th>
                                            <th>RSRQ</th>
                                            <th>SINR</th>
                                        </tr>
                                    </thead>
                                    <tbody id="ca_tbody">
                                        <tr><td colspan="8" style="text-align:center;color:#777;">—</td></tr>
                                    </tbody>
                                </table>
                            </div>
                        </div>
                    </div>
                </div>
            </div>
        </div>
    </div>

    <div id="footer"></div>
</div>
</body>
</html>
