.pragma library

// Pure logic for omarclone: no QML imports, so test/model-test.js can load it
// in node. Strings are translation keys; the panel resolves them.

var GLYPH = {
  cloud: "\u{F0163}",        // md-cloud-outline
  cloudOff: "\u{F0164}",     // md-cloud-off-outline
  cloudAlert: "\u{F09E0}",   // md-cloud-alert
  cloudUpload: "\u{F0B7E}",  // md-cloud-upload-outline
  refresh: "\u{F0450}",      // md-refresh
  folder: "\u{F0770}",       // md-folder-open
  signin: "\u{F0342}",       // md-login
  plus: "\u{F0415}",         // md-plus
  close: "\u{F0156}",        // md-close
  cog: "\u{F0493}",          // md-cog
  download: "\u{F01DA}"      // md-download
}

// States that need the user. "stopped" counts only when the service should be
// running (something is meant to be mounted).
var ALERT_STATES = ["signin", "mount-failed", "not-responding", "upload-failing", "unreachable", "stopped"]

function isAlert(state) {
  return ALERT_STATES.indexOf(String(state)) !== -1
}

function parseStatus(raw) {
  var data
  try {
    data = JSON.parse(String(raw || ""))
  } catch (e) {
    return { ok: false }
  }
  if (!data || typeof data !== "object") return { ok: false }
  var remotes = Array.isArray(data.remotes) ? data.remotes : []
  return {
    ok: data.ok === true,
    error: String(data.error || ""),
    rcloneInstalled: !!(data.rclone && data.rclone.installed),
    rcloneVersion: String((data.rclone && data.rclone.version) || ""),
    fuse: data.fuse === true,
    serviceInstalled: !!(data.service && data.service.installed),
    serviceOurs: !!(data.service && data.service.ours),
    serviceActive: !!(data.service && data.service.active === "active"),
    daemon: data.daemon === true,
    mountRoot: String(data.mountRoot || ""),
    remotes: remotes.slice(0, 200).map(normalizeRemote)
  }
}

function normalizeRemote(r) {
  r = r || {}
  return {
    name: String(r.name || ""),
    type: String(r.type || ""),
    mountable: r.mountable === true,
    enabled: r.enabled === true,
    folder: String(r.folder || r.name || ""),
    mountPoint: String(r.mountPoint || ""),
    mounted: r.mounted === true,
    responsive: r.responsive === true ? true : (r.responsive === false ? false : null),
    cacheBytes: Math.max(0, Number(r.cacheBytes) || 0),
    uploadsInProgress: Math.max(0, Number(r.uploadsInProgress) || 0),
    uploadsQueued: Math.max(0, Number(r.uploadsQueued) || 0),
    erroredFiles: Math.max(0, Number(r.erroredFiles) || 0),
    signin: r.signin === true,
    lastOk: Number(r.lastOk) || 0,
    lastError: String(r.lastError || ""),
    mountError: String(r.mountError || ""),
    state: String(r.state || "unmounted")
  }
}

// Overall bar look: one of not-installed, idle (nothing mounted),
// alert (something needs the user), uploading, ok.
function barState(status, heldAlerts) {
  if (!status || !status.ok && !status.rcloneInstalled) return "not-installed"
  if (!status.rcloneInstalled) return "not-installed"
  var enabled = 0
  var uploading = false
  for (var i = 0; i < status.remotes.length; i++) {
    var r = status.remotes[i]
    if (r.enabled) enabled++
    var held = heldAlerts ? heldAlerts[r.name] === true : isAlert(r.state)
    if (held) return "alert"
    if (r.state === "uploading") uploading = true
  }
  if (enabled === 0) return "idle"
  return uploading ? "uploading" : "ok"
}

function barGlyph(state) {
  if (state === "not-installed") return GLYPH.cloudOff
  if (state === "alert") return GLYPH.cloudAlert
  if (state === "uploading") return GLYPH.cloudUpload
  return GLYPH.cloud
}

function stateKey(state) {
  return "state." + String(state || "unmounted")
}

function counts(status) {
  var out = { remotes: 0, mounted: 0, alerts: 0, uploads: 0 }
  if (!status || !status.remotes) return out
  out.remotes = status.remotes.length
  for (var i = 0; i < status.remotes.length; i++) {
    var r = status.remotes[i]
    if (r.mounted) out.mounted++
    if (isAlert(r.state)) out.alerts++
    out.uploads += r.uploadsInProgress + r.uploadsQueued
  }
  return out
}

// Track how long each remote has been in an alert state, so one bad poll
// (a restart, a blip) neither turns the bar red nor sends a notification.
// Returns {held: {name: bool}, notify: [{name, state}], streaks, notified}.
function updateAlerts(remotes, streaks, notified, needed) {
  needed = needed || 2
  var nextStreaks = {}
  var nextNotified = {}
  var held = {}
  var notify = []
  for (var i = 0; i < remotes.length; i++) {
    var r = remotes[i]
    if (isAlert(r.state)) {
      var prev = streaks && streaks[r.name]
      var count = prev && prev.state === r.state ? prev.count + 1 : 1
      nextStreaks[r.name] = { state: r.state, count: count }
      // A sign-in problem is already latched by the helper: show it at once.
      held[r.name] = count >= needed || r.state === "signin"
      if (held[r.name]) {
        if (!notified || notified[r.name] !== r.state) notify.push({ name: r.name, state: r.state })
        nextNotified[r.name] = r.state
      } else if (notified && notified[r.name]) {
        nextNotified[r.name] = notified[r.name]
      }
    }
  }
  return { held: held, notify: notify, streaks: nextStreaks, notified: nextNotified }
}

function formatBytes(bytes, formatNumber) {
  var n = Number(bytes) || 0
  var units = ["B", "KB", "MB", "GB", "TB"]
  var i = 0
  while (n >= 1000 && i < units.length - 1) {
    n /= 1000
    i++
  }
  var decimals = i === 0 || n >= 100 ? 0 : 1
  var text = formatNumber ? formatNumber(n, decimals) : n.toFixed(decimals)
  return text + " " + units[i]
}

// Row actions available in a state, in display order.
function rowActions(r) {
  var out = []
  if (!r || !r.mountable) return out
  if (r.state === "signin" || r.state === "unreachable") out.push("signin")
  if (r.mounted) {
    out.push("refresh")
    out.push("open")
  }
  return out
}

// ---------------------------------------------------------------- wizard

// rclone limits options to some providers with a comma list, optionally
// negated with a leading "!" ("AWS,Ceph", "!AWS").
function providerMatches(filter, provider) {
  var f = String(filter || "")
  if (f === "") return true
  var negate = f.charAt(0) === "!"
  if (negate) f = f.substring(1)
  var list = f.split(",")
  var hit = list.indexOf(String(provider || "")) !== -1
  return negate ? !hit : hit
}

// Options shown in the add form for one backend.
function visibleOptions(provider, values, showAdvanced) {
  if (!provider || !Array.isArray(provider.Options)) return []
  var sub = values ? values.provider : ""
  var out = []
  for (var i = 0; i < provider.Options.length; i++) {
    var o = provider.Options[i]
    if (o.Advanced && !showAdvanced) continue
    if (!providerMatches(o.Provider, sub)) continue
    out.push(o)
  }
  return out
}

function examplesFor(option, values) {
  if (!option || !Array.isArray(option.Examples)) return []
  var sub = values ? values.provider : ""
  var out = []
  for (var i = 0; i < option.Examples.length; i++) {
    var e = option.Examples[i]
    if (!providerMatches(e.Provider, sub)) continue
    out.push({ value: String(e.Value), label: String(e.Value), description: String(e.Help || "") })
  }
  return out
}

function fieldKind(option) {
  if (!option) return "text"
  if (option.Type === "bool") return "bool"
  if (Array.isArray(option.Examples) && option.Examples.length > 0) return option.Exclusive ? "choice" : "suggest"
  return option.IsPassword ? "password" : "text"
}

// Parameters for config/create: only values the user set or that differ from
// rclone's default, so rclone keeps its own defaults.
function buildParameters(options, values) {
  var params = {}
  for (var i = 0; i < options.length; i++) {
    var o = options[i]
    if (!values || values[o.Name] === undefined || values[o.Name] === null) continue
    var v = String(values[o.Name])
    if (v === "" || v === String(o.Default)) continue
    params[o.Name] = v
  }
  return params
}

function missingRequired(options, values) {
  var out = []
  for (var i = 0; i < options.length; i++) {
    var o = options[i]
    if (!o.Required) continue
    var v = values ? values[o.Name] : undefined
    if ((v === undefined || v === null || String(v) === "") && String(o.Default || "") === "") out.push(o.Name)
  }
  return out
}

// rclone remote names: letters, digits, _ . @ + - and spaces; not starting
// with "-" or a space. Mounting additionally needs the stricter folder rule
// the helper enforces.
function validRemoteName(name) {
  return /^[A-Za-z0-9_@+][A-Za-z0-9_.@+ -]{0,63}$/.test(String(name || "")) && String(name).indexOf("..") === -1
}

// One step of rclone's config question loop, from a config/create or
// config/update reply: {done, state, option, error}.
function configStep(reply) {
  var r = reply || {}
  var state = String(r.State || "")
  return {
    done: state === "",
    state: state,
    option: r.Option || null,
    error: String(r.Error || "")
  }
}

function answerText(option, value) {
  if (!option) return String(value || "")
  if (option.Type === "bool") return value === true || value === "true" ? "true" : "false"
  return String(value === undefined || value === null ? "" : value)
}

if (typeof module !== "undefined") {
  module.exports = {
    GLYPH: GLYPH, isAlert: isAlert, parseStatus: parseStatus, barState: barState, barGlyph: barGlyph,
    stateKey: stateKey, counts: counts, updateAlerts: updateAlerts, formatBytes: formatBytes,
    rowActions: rowActions, providerMatches: providerMatches, visibleOptions: visibleOptions,
    examplesFor: examplesFor, fieldKind: fieldKind, buildParameters: buildParameters,
    missingRequired: missingRequired, validRemoteName: validRemoteName, configStep: configStep,
    answerText: answerText
  }
}
