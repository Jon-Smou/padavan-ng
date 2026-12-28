<!DOCTYPE html>
<html>
<head>
<title><#Web_Title#> - Telegram Proxy</title>
<meta http-equiv="Content-Type" content="text/html; charset=utf-8">
<meta http-equiv="Pragma" content="no-cache">
<meta http-equiv="Expires" content="-1">
<link rel="shortcut icon" href="images/favicon.ico">
<link rel="icon" href="images/favicon.png">
<link rel="stylesheet" type="text/css" href="/bootstrap/css/bootstrap.min.css">
<link rel="stylesheet" type="text/css" href="/bootstrap/css/main.css">
<link rel="stylesheet" type="text/css" href="/bootstrap/css/engage.itoggle.css">
<script type="text/javascript" src="/jquery.js"></script>
<script type="text/javascript" src="/bootstrap/js/bootstrap.min.js"></script>
<script type="text/javascript" src="/bootstrap/js/engage.itoggle.min.js"></script>
<script type="text/javascript" src="/state.js"></script>
<script type="text/javascript" src="/general.js"></script>
<script type="text/javascript" src="/itoggle.js"></script>
<script type="text/javascript" src="/popup.js"></script>
<script type="text/javascript" src="/help.js"></script>
<script>
var $j = jQuery.noConflict();
$j(document).ready(function() { init_itoggle('tg_rust_enable'); init_itoggle('tg_rust_fail_closed'); init_itoggle('tg_rust_cf_disable_tls'); });
<% login_state_hook(); %>
function initial(){ show_banner(1); show_menu(5,7,9); show_footer(); load_body(); }
function applyRule(){
    showLoading();
    document.form.action_mode.value = " Apply ";
    document.form.current_page.value = "/Advanced_Services_TgProxy.asp";
    document.form.next_page.value = "";
    document.form.submit();
}
function done_validating(action){ refreshpage(); }
</script>
</head>
<body onload="initial();" onunLoad="return unload_body();">
<div class="wrapper">
    <div class="container-fluid" style="padding-right: 0px">
        <div class="row-fluid">
            <div class="span3"><center><div id="logo"></div></center></div>
            <div class="span9"><div id="TopBanner"></div></div>
        </div>
    </div>
    <div id="Loading" class="popup_bg"></div>
    <iframe name="hidden_frame" id="hidden_frame" src="" width="0" height="0" frameborder="0"></iframe>
    <form method="post" name="form" id="ruleForm" action="/start_apply.htm" target="hidden_frame">
        <input type="hidden" name="current_page" value="Advanced_Services_TgProxy.asp">
        <input type="hidden" name="next_page" value="">
        <input type="hidden" name="next_host" value="">
        <input type="hidden" name="sid_list" value="LANHostConfig;General;Storage;">
        <input type="hidden" name="group_id" value="">
        <input type="hidden" name="action_mode" value="">
        <input type="hidden" name="action_script" value="">
        <div class="container-fluid">
            <div class="row-fluid">
                <div class="span3">
                    <div class="well sidebar-nav side_nav" style="padding: 0px;">
                        <ul id="mainMenu" class="clearfix"></ul>
                        <ul class="clearfix"><li><div id="subMenu" class="accordion"></div></li></ul>
                    </div>
                </div>
                <div class="span9">
                    <div class="box well grad_colour_dark_blue">
                        <h2 class="box_head round_top">Telegram Proxy — прозрачный туннель</h2>
                        <div class="round_bottom"><div class="row-fluid">
                            <div id="tabMenu" class="submenuBlock"></div>
                            <table width="100%" cellpadding="4" cellspacing="0" class="table">
                                <tr>
                                    <th width="50%">Telegram Rust Proxy</th>
                                    <td>
                                        <div class="main_itoggle"><div id="tg_rust_enable_on_of">
                                            <input type="checkbox" id="tg_rust_enable_fake" <% nvram_match_x("", "tg_rust_enable", "1", "value=1 checked"); %><% nvram_match_x("", "tg_rust_enable", "0", "value=0"); %>>
                                        </div></div>
                                        <div style="position: absolute; margin-left: -10000px;">
                                            <input type="radio" name="tg_rust_enable" id="tg_rust_enable_1" class="input" value="1" <% nvram_match_x("", "tg_rust_enable", "1", "checked"); %>/>
                                            <input type="radio" name="tg_rust_enable" id="tg_rust_enable_0" class="input" value="0" <% nvram_match_x("", "tg_rust_enable", "0", "checked"); %>/>
                                        </div>
                                    </td>
                                </tr>
                                <tr>
                                    <th width="50%">Блокировать Telegram при отказе туннеля</th>
                                    <td>
                                        <div class="main_itoggle"><div id="tg_rust_fail_closed_on_of">
                                            <input type="checkbox" id="tg_rust_fail_closed_fake" <% nvram_match_x("", "tg_rust_fail_closed", "1", "value=1 checked"); %><% nvram_match_x("", "tg_rust_fail_closed", "0", "value=0"); %>>
                                        </div></div>
                                        <div style="position: absolute; margin-left: -10000px;">
                                            <input type="radio" name="tg_rust_fail_closed" id="tg_rust_fail_closed_1" class="input" value="1" <% nvram_match_x("", "tg_rust_fail_closed", "1", "checked"); %>/>
                                            <input type="radio" name="tg_rust_fail_closed" id="tg_rust_fail_closed_0" class="input" value="0" <% nvram_match_x("", "tg_rust_fail_closed", "0", "checked"); %>/>
                                        </div>
                                    </td>
                                </tr>
                                <tr>
                                    <th width="50%">Cloudflare WebSocket без TLS — экспериментальный режим</th>
                                    <td>
                                        <div class="main_itoggle"><div id="tg_rust_cf_disable_tls_on_of">
                                            <input type="checkbox" id="tg_rust_cf_disable_tls_fake" <% nvram_match_x("", "tg_rust_cf_disable_tls", "1", "value=1 checked"); %><% nvram_match_x("", "tg_rust_cf_disable_tls", "0", "value=0"); %>>
                                        </div></div>
                                        <div style="position: absolute; margin-left: -10000px;">
                                            <input type="radio" name="tg_rust_cf_disable_tls" id="tg_rust_cf_disable_tls_1" class="input" value="1" <% nvram_match_x("", "tg_rust_cf_disable_tls", "1", "checked"); %>/>
                                            <input type="radio" name="tg_rust_cf_disable_tls" id="tg_rust_cf_disable_tls_0" class="input" value="0" <% nvram_match_x("", "tg_rust_cf_disable_tls", "0", "checked"); %>/>
                                        </div>
                                    </td>
                                </tr>
                                <tr><td colspan="2"><div class="alert alert-warning" style="margin: 6px 0;">
                                    Внимание: режим без TLS использует обычный WebSocket по TCP/80. Данные соединения и метаданные Telegram не защищены TLS на участке до Cloudflare. Включайте только для краткого диагностического теста. По умолчанию выключено.
                                </div></td></tr>
                                <tr><td colspan="2"><div class="alert alert-info" style="margin: 6px 0;">
                                    Перехватывается только TCP-трафик Telegram из локальной сети и направляется через Cloudflare WebSocket upstream. Остальной трафик идёт напрямую. По умолчанию при отказе туннеля Telegram использует обычное подключение напрямую. Включите отдельную опцию выше, если хотите блокировать Telegram при отказе туннеля.
                                </div></td></tr>
                                <tr><td colspan="2"><div class="alert alert-warning" style="margin: 6px 0;">
                                    После включения нажмите «Применить». Дождитесь перезапуска сетевых правил. Доступность Telegram зависит от соединения с upstream.
                                </div></td></tr>
                            </table>
                            <table class="table"><tr><td style="border: 0 none;"><center>
                                <input class="btn btn-primary" style="width: 219px" onclick="applyRule();" type="button" value="<#CTL_apply#>" />
                            </center></td></tr></table>
                        </div></div>
                    </div>
                </div>
            </div>
        </div>
    </form>
    <div id="footer"></div>
</div>
</body>
</html>
