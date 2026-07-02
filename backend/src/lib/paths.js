// Central resolution of runtime-writable state paths.
//
// The backend historically writes next to its own source tree (JWT secret in
// src/config/config.json, uploaded report templates, backups). That is fine for
// the Docker image but breaks on read-only installs such as the Nix store.
//
// Set PWNDOC_HOME to relocate all mutable state under a single writable
// directory (e.g. /var/lib/pwndoc). When PWNDOC_HOME is unset the original
// in-tree layout is preserved, so dev and Docker behaviour is unchanged.
var path = require('path')

var srcDir = path.join(__dirname, '..')   // backend/src
var appDir = path.join(srcDir, '..')      // backend
var home = process.env.PWNDOC_HOME

module.exports = {
    // Directory holding server.key / server.cert for the backend HTTPS listener.
    sslDir: home ? path.join(home, 'ssl') : path.join(appDir, 'ssl'),
    // config.json (stores the generated JWT secrets, must persist across restarts).
    configFile: home ? path.join(home, 'config', 'config.json') : path.join(srcDir, 'config', 'config.json'),
    // Directory holding uploaded .docx report templates.
    reportTemplates: home ? path.join(home, 'report-templates') : path.join(appDir, 'report-templates'),
    // Directory holding backup archives and their transient work files.
    backup: home ? path.join(home, 'backup') : path.join(appDir, 'backup'),
}
