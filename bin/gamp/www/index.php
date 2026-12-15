<?php
// Page d'accueil de gamp (http://localhost/), livrée et mise à jour avec gamp : ne pas la modifier ici.
// Pour la remplacer : créer www/index.php ou www/index.html.
// Données : home.json, écrit par gamp à chaque génération de la configuration d'Apache.
// Compatible PHP 5.6 : la page tourne avec la branche PHP par défaut, quelle qu'elle soit.

$data = array();
$file = getenv('GAMP_HOME_DATA');
if ($file && is_file($file)) {
    $json = json_decode(file_get_contents($file), true);
    if (is_array($json)) $data = $json;
}

function h($s) { return htmlspecialchars((string) $s, ENT_QUOTES, 'UTF-8'); }
function v($a, $k, $d = null) { return is_array($a) && isset($a[$k]) ? $a[$k] : $d; }
function url($scheme, $host, $port) {
    $std = $scheme === 'https' ? 443 : 80;
    return $scheme . '://' . $host . ($port && $port != $std ? ':' . $port : '') . '/';
}
function listening($port) {
    if (!$port) return false;
    $s = @fsockopen('127.0.0.1', (int) $port, $errno, $errstr, 0.3);
    if ($s) { fclose($s); return true; }
    return false;
}
// Même règle que gamp pour un nom d'hôte <dossier>.localhost
function valid_host($name) {
    return strlen($name) <= 243 && preg_match('/^[a-z0-9_]([a-z0-9_-]{0,61}[a-z0-9_])?(\.[a-z0-9_]([a-z0-9_-]{0,61}[a-z0-9_])?)*$/', $name);
}

// Version lue à côté de la page : home.json n'est réécrit qu'à la génération d'Apache, pas par gamp self-update
$version = is_file(__DIR__ . '/../VERSION') ? trim(file_get_contents(__DIR__ . '/../VERSION')) : v($data, 'gamp', '');

$apache = v($data, 'apache', array());
$php = v($data, 'php', array());
$mariadb = v($data, 'mariadb');
$mailpit = v($data, 'mailpit');
$httpPort = v($apache, 'httpPort', 80);
$httpsPort = v($apache, 'httpsPort');
$www = v($data, 'www', $_SERVER['DOCUMENT_ROOT']);
$phpDefault = v($php, 'default');
$known = array();
foreach (v($data, 'sites', array()) as $s) $known[$s['name']] = $s;

$icon = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64"><defs><linearGradient id="g" x1="0" y1="0" x2="1" y2="1">'
    . '<stop offset="0" stop-color="#6366f1"/><stop offset="1" stop-color="#0ea5e9"/></linearGradient></defs>'
    . '<rect width="64" height="64" rx="15" fill="url(#g)"/>'
    . '<circle cx="30" cy="27" r="10" fill="none" stroke="#fff" stroke-width="6"/>'
    . '<path d="M40 17v21c0 8-5 12-11 12-4 0-7-1-9-4" fill="none" stroke="#fff" stroke-width="6" stroke-linecap="round"/></svg>';

// Adresses d'un dossier de www/ : https (dans le certificat), http (<dossier>.localhost), ./dossier ; la première possible est celle du clic.
function links($name) {
    global $known, $httpPort, $httpsPort;
    $host = strtolower($name);
    $ok = valid_host($host);
    $l = array(
        'https' => $httpsPort && $ok && isset($known[$name]) ? url('https', $host . '.localhost', $httpsPort) : null,
        'http' => $ok ? url('http', $host . '.localhost', $httpPort) : null,
        'path' => '/' . rawurlencode($name) . '/',
    );
    $l['main'] = $l['https'] ? $l['https'] : ($l['http'] ? $l['http'] : $l['path']);
    $l['why'] = array(
        'https' => !$httpsPort ? 'HTTPS inactif (gamp https install)' : (!$ok ? 'nom de dossier inutilisable comme nom d\'hôte' : 'pas encore dans le certificat (gamp apache restart)'),
        'http' => 'nom de dossier inutilisable comme nom d\'hôte',
    );
    return $l;
}

$tool = isset($_GET['tool']) ? $_GET['tool'] : '';

// ---------------------------------------------------------------------------------------------------------------
// phpinfo / xdebug_info (dans les cadres de « PHP infos »)
// ---------------------------------------------------------------------------------------------------------------
if (($tool === 'phpinfo' || $tool === 'xdebug_info') && function_exists($tool)) {
    ob_start();
    call_user_func($tool);
    echo str_replace('<a ', '<a target="_blank" ', ob_get_clean());
    exit;
}

// ---------------------------------------------------------------------------------------------------------------
// Diagnostic
// ---------------------------------------------------------------------------------------------------------------
function https_check($url) {
    if (!function_exists('curl_init')) return array(false, 'extension curl absente');
    $ch = curl_init($url);
    curl_setopt($ch, CURLOPT_NOBODY, true);
    curl_setopt($ch, CURLOPT_RETURNTRANSFER, true);
    curl_setopt($ch, CURLOPT_CONNECTTIMEOUT, 3);
    curl_setopt($ch, CURLOPT_TIMEOUT, 5);
    $ok = curl_exec($ch) !== false;
    $err = curl_error($ch);
    if (PHP_VERSION_ID < 80000) curl_close($ch);
    return array($ok, $err);
}

$checks = array();
if ($tool === 'diag') {
    // [état ok|ko|info, nom, détail, piste]
    $ext = function ($name) { return extension_loaded($name); };
    $checks[] = array('info', 'PHP', PHP_VERSION . (PHP_ZTS ? ' ZTS' : ' NTS') . ' · ' . php_sapi_name() . ' · ' . (php_ini_loaded_file() ? php_ini_loaded_file() : 'aucun php.ini'), '');
    foreach (array('curl', 'mbstring', 'openssl', 'mysqli', 'pdo_mysql') as $e) {
        $checks[] = array($ext($e) ? 'ok' : 'ko', $e, $ext($e) ? 'chargée' : 'absente', $ext($e) ? '' : "Ajouter $e à [php.extensions] enabled (gamp config set php.extensions enabled ...) puis gamp php config");
    }
    list($ok, $err) = https_check('https://curl.se/');
    $checks[] = array($ok ? 'ok' : 'ko', 'HTTPS sortant', $ok ? 'https://curl.se répond, certificats reconnus' : $err,
        $ok ? '' : 'Certificats racines de PHP : gamp php cacert (ou pas de réseau)');
    if ($httpsPort) {
        $u = url('https', 'localhost', $httpsPort);
        list($ok, $err) = https_check($u);
        $checks[] = array($ok ? 'ok' : 'ko', 'HTTPS local', $ok ? "PHP fait confiance aux sites https://*.localhost (appels entre projets)" : "$u : $err",
            $ok ? '' : 'CA de gamp absente du cacert.pem de PHP : gamp https install, puis gamp php config');
    }
    if ($mariadb) {
        $up = listening(v($mariadb, 'port'));
        $checks[] = array($up ? 'ok' : 'ko', 'MariaDB', '127.0.0.1:' . v($mariadb, 'port') . ($up ? ' répond' : ' ne répond pas'), $up ? '' : 'gamp mariadb start');
    }
    if ($mailpit) {
        $up = listening(v($mailpit, 'smtpPort'));
        $checks[] = array($up ? 'ok' : 'ko', 'Mailpit', 'mail() → ' . ini_get('SMTP') . ':' . ini_get('smtp_port') . ($up ? ', Mailpit écoute' : ', Mailpit arrêté'), $up ? '' : 'gamp mailpit run');
    }
    if ($ext('imagick')) {
        $msg = '';
        try {
            $im = new Imagick();
            $im->newImage(1, 1, new ImagickPixel('#ffffff'));
            $im->setImageFormat('png');
            $ok = strpos($im->getImagesBlob(), "\x89PNG\r\n\x1a\n") === 0;
            if (!$ok) $msg = 'PNG invalide';
        } catch (Exception $e) { $ok = false; $msg = $e->getMessage(); }
        $checks[] = array($ok ? 'ok' : 'ko', 'Imagick', $ok ? 'image PNG créée' : $msg, $ok ? '' : 'gamp php extension install imagick --force');
    } else {
        $checks[] = array('info', 'Imagick', 'non installée', 'gamp php extension install imagick');
    }
    $checks[] = array('info', 'Xdebug', $ext('xdebug') ? phpversion('xdebug') . ' · mode ' . ini_get('xdebug.mode') : 'non installé', $ext('xdebug') ? '' : 'gamp php extension install xdebug');
    $checks[] = array('info', 'OPcache', function_exists('opcache_get_status') && @opcache_get_status(false) ? 'actif' : 'inactif', '');
    if ($ext('sockets')) {
        foreach (array('IPv4' => AF_INET, 'IPv6' => AF_INET6) as $label => $family) {
            $sock = @socket_create($family, SOCK_STREAM, SOL_TCP);
            $checks[] = array($sock ? 'ok' : 'ko', "Socket $label", $sock ? 'création possible' : socket_strerror(socket_last_error()), '');
            if ($sock) socket_close($sock);
        }
    }
    $checks[] = array('info', 'Heure', date('d/m/Y H:i:s') . ' · ' . date_default_timezone_get(), '');
}

// ---------------------------------------------------------------------------------------------------------------
// Accueil : sites, fichiers, outils
// ---------------------------------------------------------------------------------------------------------------
$sites = $files = $tools = array();
if ($tool === '') {
    $names = @scandir($www);
    $names = $names ? array_values(array_filter($names, function ($n) { return $n !== '' && $n[0] !== '.'; })) : array();
    natcasesort($names);
    foreach ($names as $name) {
        $path = $www . DIRECTORY_SEPARATOR . $name;
        if (is_dir($path)) {
            if (preg_match('/^(phpmyadmin|adminer)/i', $name)) {
                $l = links($name);
                $label = preg_replace(array('/^phpmyadmin/i', '/^adminer/i', '/-all-languages$|-english$/i', '/[-_](\d)/'), array('phpMyAdmin', 'Adminer', '', ' $1'), $name);
                $tools[] = array('label' => $label, 'url' => $l['main']);
                continue;
            }
            $s = isset($known[$name]) ? $known[$name] : array();
            $sites[] = array('name' => $name, 'link' => is_link($path), 'links' => links($name), 'php' => v($s, 'php'), 'root' => v($s, 'root'));
        } elseif (is_file($path)) {
            if (preg_match('/^adminer.*\.php$/i', $name)) { $tools[] = array('label' => 'Adminer', 'url' => '/' . rawurlencode($name)); continue; }
            if (preg_match('/^index\.(php|html?)$|\.code-workspace$/i', $name)) continue;
            $files[] = array('name' => $name, 'url' => '/' . rawurlencode($name));
        }
    }
    array_unshift($tools, array('label' => 'PHP infos', 'url' => '?tool=phpinfos'), array('label' => 'Diagnostic', 'url' => '?tool=diag'));
    if ($mailpit) $tools[] = array('label' => 'Mailpit', 'url' => url('http', 'localhost', v($mailpit, 'httpPort')));
}

// Bandeau des services
$services = array();
$services[] = array(true, 'Apache ' . v($apache, 'version'), 'HTTP ' . $httpPort . ($httpsPort ? ' · HTTPS ' . $httpsPort : ' · HTTPS inactif'), null);
$branches = array();
foreach (v($php, 'branches', array()) as $b) $branches[] = $b['branch'];
$services[] = array(true, 'PHP ' . PHP_VERSION . (PHP_ZTS ? ' ZTS' : ' NTS'), count($branches) > 1 ? 'défaut ' . $phpDefault . ' · ' . implode(', ', $branches) : 'défaut ' . $phpDefault, null);
if ($mariadb) $services[] = array(listening(v($mariadb, 'port')), 'MariaDB ' . v($mariadb, 'version'), '127.0.0.1:' . v($mariadb, 'port'), null);
if ($mailpit) $services[] = array(listening(v($mailpit, 'httpPort')), 'Mailpit ' . v($mailpit, 'version'), 'SMTP ' . v($mailpit, 'smtpPort'), url('http', 'localhost', v($mailpit, 'httpPort')));

$title = 'gamp' . ($tool === 'diag' ? ' · Diagnostic' : ($tool === 'phpinfos' ? ' · PHP infos' : ''));
?><!DOCTYPE html>
<html lang="fr">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title><?= h($title) ?></title>
<link rel="icon" type="image/svg+xml" href="data:image/svg+xml,<?= rawurlencode($icon) ?>">
<style>
:root { color-scheme: light dark; --bg: #f5f6f8; --panel: #fff; --text: #1c2330; --muted: #6b7484; --line: #e3e6eb; --hover: #f0f3f8; --accent: #3b63e6; --ok: #16a34a; --ko: #dc2626; --off: #a3aab5; --shadow: 0 6px 24px rgba(20, 30, 50, .12); }
@media (prefers-color-scheme: dark) { :root { --bg: #11151b; --panel: #181e26; --text: #e4e8ee; --muted: #8d97a7; --line: #262e39; --hover: #1f2731; --accent: #7aa2ff; --off: #59626f; --shadow: 0 6px 24px rgba(0, 0, 0, .5); } }
* { box-sizing: border-box; }
body { margin: 0; background: var(--bg); color: var(--text); font: 15px/1.5 system-ui, "Segoe UI", sans-serif; }
a { color: var(--accent); text-decoration: none; }
a:hover { text-decoration: underline; }
code { font: 13px ui-monospace, Consolas, monospace; }
header { position: sticky; top: 0; z-index: 5; background: var(--bg); border-bottom: 1px solid var(--line); }
.wrap { max-width: 1180px; margin: 0 auto; padding: 0 24px; }
.top { display: flex; align-items: center; gap: 12px; padding-top: 18px; }
.top svg { width: 30px; height: 30px; }
.top h1 { margin: 0; font-size: 22px; letter-spacing: -.01em; }
.top h1 a { color: inherit; text-decoration: none; }
.top .ver { color: var(--muted); font-size: 13px; }
.services { display: flex; flex-wrap: wrap; gap: 8px; margin: 12px 0; }
.chip { display: inline-flex; align-items: center; gap: 7px; padding: 4px 10px; border: 1px solid var(--line); border-radius: 999px; background: var(--panel); font-size: 13px; }
.chip span { color: var(--muted); }
.dot { width: 8px; height: 8px; border-radius: 50%; background: var(--off); flex: none; }
.dot.on { background: var(--ok); }
#search { width: 100%; margin: 0 0 16px; padding: 10px 14px; font: inherit; color: inherit; background: var(--panel); border: 1px solid var(--line); border-radius: 8px; outline: none; }
#search:focus { border-color: var(--accent); }
main { padding: 20px 0 40px; }
.cols { display: grid; grid-template-columns: minmax(0, 2fr) minmax(0, 1fr) minmax(0, 1fr); gap: 20px; align-items: start; }
@media (max-width: 860px) { .cols { grid-template-columns: 1fr; } }
h2 { margin: 0 0 8px; font-size: 12px; font-weight: 600; text-transform: uppercase; letter-spacing: .07em; color: var(--muted); }
ul.list { list-style: none; margin: 0; padding: 6px; background: var(--panel); border: 1px solid var(--line); border-radius: 10px; }
ul.list li { display: flex; align-items: center; gap: 6px; border-radius: 6px; }
ul.list li:hover { background: var(--hover); }
ul.list li > a { flex: 1; min-width: 0; display: flex; align-items: center; gap: 8px; padding: 6px 8px; color: var(--text); overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
ul.list li > a:hover { text-decoration: none; color: var(--accent); }
.ico { width: 18px; text-align: center; flex: none; }
.tag { font-size: 11px; color: var(--muted); border: 1px solid var(--line); border-radius: 4px; padding: 0 5px; flex: none; }
.empty { color: var(--muted); padding: 6px 8px; }
details.menu { position: relative; flex: none; }
details.menu summary { list-style: none; cursor: pointer; padding: 2px 9px; margin-right: 4px; border-radius: 6px; color: var(--muted); font-weight: 700; }
details.menu summary::-webkit-details-marker { display: none; }
details.menu summary:hover, details.menu[open] summary { background: var(--line); color: var(--text); }
details.menu div { position: absolute; right: 4px; top: calc(100% + 4px); z-index: 10; min-width: 270px; padding: 6px; background: var(--panel); border: 1px solid var(--line); border-radius: 8px; box-shadow: var(--shadow); }
details.menu div a, details.menu div span { display: block; padding: 6px 10px; border-radius: 5px; font-size: 13px; white-space: nowrap; }
details.menu div a:hover { background: var(--hover); text-decoration: none; }
details.menu div b { display: inline-block; width: 54px; font-weight: 600; color: var(--text); }
details.menu div span { color: var(--off); cursor: default; }
details.menu div span b { color: var(--off); }
details.menu div small { display: block; padding-left: 54px; font-size: 11px; }
footer { color: var(--muted); font-size: 13px; padding-bottom: 32px; }
table.diag { width: 100%; border-collapse: collapse; background: var(--panel); border: 1px solid var(--line); border-radius: 10px; overflow: hidden; }
table.diag td { padding: 9px 14px; border-top: 1px solid var(--line); vertical-align: top; }
table.diag tr:first-child td { border-top: 0; }
table.diag td:first-child { width: 28px; }
table.diag td:nth-child(2) { width: 170px; white-space: nowrap; }
table.diag .hint { color: var(--muted); font-size: 13px; }
.badge { display: inline-block; width: 10px; height: 10px; border-radius: 50%; margin-top: 6px; background: var(--off); }
.badge.ok { background: var(--ok); }
.badge.ko { background: var(--ko); }
.frames { display: flex; height: calc(100vh - 130px); }
.frames iframe { flex: 1; border: 0; border-right: 1px solid var(--line); background: #fff; }
</style>
</head>
<body>
<header>
    <div class="wrap">
        <div class="top">
            <?= $icon ?>
            <h1><a href="/">gamp</a></h1>
            <span class="ver"><?= h($version) ?></span>
            <?php if ($tool !== ''): ?><span class="ver">· <?= $tool === 'diag' ? 'Diagnostic' : 'PHP infos' ?> · <a href="/">accueil</a></span><?php endif ?>
        </div>
        <div class="services">
<?php foreach ($services as $s): ?>
            <<?= $s[3] ? 'a href="' . h($s[3]) . '"' : 'div' ?> class="chip"><i class="dot<?= $s[0] ? ' on' : '' ?>"></i><?= h($s[1]) ?> <span><?= h($s[2]) ?></span></<?= $s[3] ? 'a' : 'div' ?>>
<?php endforeach ?>
        </div>
<?php if ($tool === ''): ?>
        <input type="search" id="search" placeholder="Rechercher un site, un fichier, un outil… (Entrée ouvre le premier)" autofocus autocomplete="off">
<?php endif ?>
    </div>
</header>

<?php if ($tool === 'phpinfos'): ?>
<div class="frames">
    <iframe src="?tool=phpinfo" title="phpinfo"></iframe>
<?php if (function_exists('xdebug_info')): ?>
    <iframe src="?tool=xdebug_info" title="xdebug_info"></iframe>
<?php endif ?>
</div>

<?php elseif ($tool === 'diag'): ?>
<main class="wrap">
    <table class="diag">
<?php foreach ($checks as $c): ?>
        <tr>
            <td><i class="badge <?= h($c[0]) ?>"></i></td>
            <td><strong><?= h($c[1]) ?></strong></td>
            <td><?= h($c[2]) ?><?php if ($c[3]): ?><div class="hint"><?= h($c[3]) ?></div><?php endif ?></td>
        </tr>
<?php endforeach ?>
    </table>
</main>

<?php else: ?>
<main class="wrap">
    <div class="cols">
        <section>
            <h2>Sites</h2>
            <ul class="list" id="sites">
<?php if (!$sites): ?>
                <li class="empty">Aucun site : créer un dossier dans <code><?= h($www) ?></code>.</li>
<?php endif ?>
<?php foreach ($sites as $s): $l = $s['links']; ?>
                <li data-name="<?= h($s['name']) ?>">
                    <a href="<?= h($l['main']) ?>" title="<?= h($l['main']) ?>"><span class="ico"><?= $s['link'] ? '🔗' : '📁' ?></span><?= h($s['name']) ?></a>
<?php if ($s['php'] && $s['php'] !== $phpDefault): ?>
                    <span class="tag" title="Branche PHP du site">PHP <?= h($s['php']) ?></span>
<?php endif ?>
<?php if ($s['root']): ?>
                    <span class="tag" title="Sous-dossier servi">/<?= h($s['root']) ?></span>
<?php endif ?>
                    <details class="menu">
                        <summary title="Ouvrir autrement">⋯</summary>
                        <div>
<?php foreach (array('https' => 'HTTPS', 'http' => 'HTTP') as $k => $label): ?>
<?php if ($l[$k]): ?>
                            <a href="<?= h($l[$k]) ?>"><b><?= $label ?></b><?= h($l[$k]) ?></a>
<?php else: ?>
                            <span><b><?= $label ?></b>indisponible<small><?= h($l['why'][$k]) ?></small></span>
<?php endif ?>
<?php endforeach ?>
                            <a href="<?= h($l['path']) ?>"><b>Dossier</b>localhost<?= h($l['path']) ?><small>sans les réglages du site (PHP, sous-dossier)</small></a>
                        </div>
                    </details>
                </li>
<?php endforeach ?>
            </ul>
        </section>
        <section>
            <h2>Fichiers</h2>
            <ul class="list">
<?php if (!$files): ?>
                <li class="empty">Aucun fichier</li>
<?php endif ?>
<?php foreach ($files as $f): ?>
                <li data-name="<?= h($f['name']) ?>"><a href="<?= h($f['url']) ?>"><span class="ico">📄</span><?= h($f['name']) ?></a></li>
<?php endforeach ?>
            </ul>
        </section>
        <section>
            <h2>Outils</h2>
            <ul class="list">
<?php foreach ($tools as $t): ?>
                <li data-name="<?= h($t['label']) ?>"><a href="<?= h($t['url']) ?>"><span class="ico">⚙️</span><?= h($t['label']) ?></a></li>
<?php endforeach ?>
            </ul>
        </section>
    </div>
</main>
<footer class="wrap">
    Page de gamp. Pour la remplacer : créer <code>index.php</code> ou <code>index.html</code> dans <code><?= h($www) ?></code>. État complet : <code>gamp status</code>.
</footer>
<script>
(function () {
    var search = document.getElementById('search');
    var items = Array.prototype.slice.call(document.querySelectorAll('li[data-name]'));
    var menus = Array.prototype.slice.call(document.querySelectorAll('details.menu'));
    var escape = function (c) { return c.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'); };
    search.addEventListener('input', function () {
        var q = search.value.replace(/\s+/g, '');
        var re = new RegExp(q.split('').map(escape).join('.*'), 'i');
        items.forEach(function (li) { li.style.display = !q || re.test(li.getAttribute('data-name')) ? '' : 'none'; });
    });
    search.addEventListener('keydown', function (e) {
        if (e.key === 'Enter') {
            var first = items.filter(function (li) { return li.style.display !== 'none'; })[0];
            if (first) { e.preventDefault(); first.querySelector('a').click(); }
        } else if (e.key === 'Escape') {
            search.value = ''; search.dispatchEvent(new Event('input'));
        }
    });
    // Un seul menu ouvert ; fermé par un clic ailleurs ou Échap
    menus.forEach(function (d) {
        d.addEventListener('toggle', function () { if (d.open) menus.forEach(function (o) { if (o !== d) o.open = false; }); });
    });
    document.addEventListener('click', function (e) { menus.forEach(function (d) { if (!d.contains(e.target)) d.open = false; }); });
    document.addEventListener('keydown', function (e) { if (e.key === 'Escape') menus.forEach(function (d) { d.open = false; }); });
})();
</script>
<?php endif ?>
</body>
</html>
