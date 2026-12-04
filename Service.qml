import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import "Model.js" as Model

// Polls bin/omarclone for status, runs one action at a time, keeps mounted
// remotes fresh, drives the add / sign-in question loop, and notifies.
Item {
  id: root

  property var settings: ({})
  property bool panelOpen: false
  property var strings: null

  readonly property string helper: Qt.resolvedUrl("bin/omarclone").toString().replace(/^file:\/\//, "")

  property var status: ({ ok: false, rcloneInstalled: false, remotes: [] })
  property bool loaded: false
  property string lastError: ""
  property string actionMessage: ""
  property bool actionFailed: false
  property string busyRemote: ""
  property string busyAction: ""
  readonly property bool busy: actionProcess.running

  // alert bookkeeping (Model.updateAlerts)
  property var alertStreaks: ({})
  property var alertNotified: ({})
  property var heldAlerts: ({})

  readonly property string barState: loaded ? Model.barState(status, heldAlerts) : "idle"
  readonly property int refreshMinutes: intSetting("refreshMinutes", 10, 1, 240)
  readonly property bool notifications: setting("notifications", true) !== false

  function t(key) { return strings ? strings.t(key) : key }

  function setting(name, fallback) {
    var value = settings ? settings[name] : undefined
    return value === undefined || value === null ? fallback : value
  }

  function intSetting(name, fallback, min, max) {
    var n = parseInt(String(setting(name, fallback)), 10)
    if (!isFinite(n)) n = fallback
    return Math.max(min, Math.min(max, n))
  }

  // ------------------------------------------------------------ status

  property bool _pollAgain: false

  function poll() {
    if (statusProcess.running) {
      _pollAgain = true
      return
    }
    _pollAgain = false
    statusProcess.command = ["python3", helper, "status"]
    statusProcess.running = true
  }

  function applyStatus(raw) {
    var parsed = Model.parseStatus(raw)
    if (!parsed.ok) {
      lastError = t("error.statusUnreadable")
      return
    }
    var alerts = Model.updateAlerts(parsed.remotes, alertStreaks, alertNotified, 2)
    alertStreaks = alerts.streaks
    alertNotified = alerts.notified
    heldAlerts = alerts.held
    status = parsed
    loaded = true
    lastError = ""
    if (notifications) {
      for (var i = 0; i < alerts.notify.length; i++) notify(alerts.notify[i])
    }
  }

  function notify(item) {
    var title = strings ? strings.t("notify.title").arg(item.name) : item.name
    var body = t("notify." + item.state)
    Quickshell.execDetached(["omarchy-notification-send", "--app-name", "omarclone", "-g", Model.GLYPH.cloudAlert,
                             "-u", item.state === "signin" ? "critical" : "normal", title, body])
  }

  // ------------------------------------------------------------ actions

  function run(action, remote, extra) {
    if (actionProcess.running) return false
    busyAction = action
    busyRemote = remote || ""
    actionMessage = ""
    actionFailed = false
    var cmd = ["python3", helper, action].concat(extra || [])
    if (remote) cmd = cmd.concat(["--", remote])
    actionProcess.command = cmd
    actionProcess.running = true
    return true
  }

  function mount(remote) { run("mount", remote) }
  function unmount(remote, force) { run("unmount", remote, force ? ["--force"] : null) }
  function refreshRemote(remote) { run("refresh", remote) }
  function remount(remote) { run("remount", remote) }
  function forget(remote) { run("forget", remote, ["--force"]) }
  function deleteRemote(remote) { run("delete-remote", remote, ["--force"]) }
  // Undo a remote the add wizard started but didn't finish; fine if rclone never saved it.
  function discardRemote(remote) { run("delete-remote", remote, ["--force", "--missing-ok"]) }
  function setup() { run("setup", "") }

  function installRclone() {
    Quickshell.execDetached(["omarchy-launch-floating-terminal-with-presentation", "omarchy-pkg-add rclone fuse3"])
    installWatch.ticks = 0
    installWatch.running = true
  }

  function openFolder(path) {
    if (path) Qt.openUrlExternally("file://" + encodeURI(path))
  }

  // rclone's own terminal flow, for anything the panel can't answer.
  function reconnectInTerminal(remote) {
    Quickshell.execDetached(["omarchy-launch-floating-terminal-with-presentation",
                             "rclone config reconnect " + shellQuote(remote + ":")])
  }

  function configInTerminal() {
    Quickshell.execDetached(["omarchy-launch-floating-terminal-with-presentation", "rclone config"])
  }

  function shellQuote(s) {
    return "'" + String(s).replace(/'/g, "'\\''") + "'"
  }

  // Periodic refresh of mounted remotes: picks up changes made elsewhere for
  // backends that don't push them (iCloud), and doubles as the health probe.
  property var _refreshQueue: []

  function refreshAllMounted() {
    var q = []
    for (var i = 0; i < status.remotes.length; i++) {
      if (status.remotes[i].mounted) q.push(status.remotes[i].name)
    }
    _refreshQueue = q
    nextBackgroundRefresh()
  }

  function nextBackgroundRefresh() {
    if (backgroundRefresh.running || _refreshQueue.length === 0) return
    var name = _refreshQueue[0]
    _refreshQueue = _refreshQueue.slice(1)
    backgroundRefresh.command = ["python3", helper, "refresh", "--", name]
    backgroundRefresh.running = true
  }

  // ------------------------------------------------------------ rc (wizard)

  signal rcReply(string tag, bool ok, var result, string error)

  property string _rcTag: ""
  property string _rcInput: ""
  readonly property bool rcBusy: rcProcess.running
  property string oauthUrl: ""
  property bool _oauthOpened: false

  // Parameters travel on stdin, never argv: they can hold passwords.
  function rcCall(tag, command, params) {
    if (rcProcess.running) return false
    _rcTag = tag
    _rcInput = JSON.stringify(params || {})
    oauthUrl = ""
    _oauthOpened = false
    rcProcess.command = ["python3", helper, "rc", command]
    rcProcess.running = true
    return true
  }

  function cancelOauth() {
    Quickshell.execDetached(["python3", helper, "rc", "config/oauthstop"])
  }

  Process {
    id: rcProcess
    stdinEnabled: true
    stdout: StdioCollector { id: rcOut; waitForEnd: true }
    onStarted: {
      write(root._rcInput)
      root._rcInput = ""
      stdinEnabled = false
    }
    onExited: function(exitCode) {
      stdinEnabled = true
      var reply = null
      try { reply = JSON.parse(String(rcOut.text || "")) } catch (e) { reply = null }
      if (reply && reply.ok === true) root.rcReply(root._rcTag, true, reply.result, "")
      else root.rcReply(root._rcTag, false, null, reply && reply.error ? String(reply.error) : root.t("error.rcFailed"))
      root.oauthUrl = ""
    }
  }

  // While a config step runs, rclone may be waiting on a browser sign-in.
  Timer {
    interval: 1000
    repeat: true
    running: rcProcess.running && (root._rcTag === "create" || root._rcTag === "step" || root._rcTag === "signin")
    onTriggered: if (!oauthProcess.running) oauthProcess.running = true
  }

  Process {
    id: oauthProcess
    command: ["python3", root.helper, "rc", "config/oauthstatus"]
    stdout: StdioCollector { id: oauthOut; waitForEnd: true }
    onExited: {
      var reply = null
      try { reply = JSON.parse(String(oauthOut.text || "")) } catch (e) { reply = null }
      var url = reply && reply.ok && reply.result ? String(reply.result.authUrl || "") : ""
      // Only ever open rclone's own local sign-in page.
      if (/^http:\/\/127\.0\.0\.1:\d+\//.test(url)) {
        root.oauthUrl = url
        if (!root._oauthOpened) {
          root._oauthOpened = true
          Qt.openUrlExternally(url)
        }
      }
    }
  }

  // ------------------------------------------------------------ processes

  Process {
    id: statusProcess
    stdout: StdioCollector { id: statusOut; waitForEnd: true }
    onExited: function(exitCode) {
      root.applyStatus(statusOut.text)
      if (root._pollAgain) root.poll()
    }
  }

  Process {
    id: actionProcess
    stdout: StdioCollector { id: actionOut; waitForEnd: true }
    onExited: function(exitCode) {
      var reply = null
      try { reply = JSON.parse(String(actionOut.text || "")) } catch (e) { reply = null }
      root.actionFailed = !(reply && reply.ok === true)
      root.actionMessage = root.actionFailed ? String(reply && reply.error ? reply.error : root.t("error.actionFailed")) : ""
      root.actionCode = reply && reply.code ? String(reply.code) : ""
      var finished = root.busyAction
      var remote = root.busyRemote
      root.busyAction = ""
      root.busyRemote = ""
      root.actionDone(finished, remote, !root.actionFailed, root.actionCode)
      root.poll()
      settle.ticks = 0
      settle.restart()
    }
  }

  property string actionCode: ""
  signal actionDone(string action, string remote, bool ok, string code)

  Process {
    id: backgroundRefresh
    stdout: StdioCollector { waitForEnd: true }
    onExited: {
      if (root._refreshQueue.length > 0) root.nextBackgroundRefresh()
      else root.poll()
    }
  }

  // ------------------------------------------------------------ timers

  Timer {
    // Status: every 30 s, every 2 s while the panel is open.
    interval: root.panelOpen ? 2000 : 30000
    repeat: true
    running: true
    triggeredOnStart: true
    onTriggered: root.poll()
  }

  Timer {
    interval: root.refreshMinutes * 60 * 1000
    repeat: true
    running: root.loaded && root.status.daemon
    onTriggered: root.refreshAllMounted()
  }

  Timer {
    // A mount or restart settles over a few seconds; re-poll a few times.
    id: settle
    property int ticks: 0
    interval: 1500
    repeat: true
    onTriggered: {
      ticks++
      root.poll()
      if (ticks >= 4) running = false
    }
  }

  Timer {
    // After "Install rclone", watch for it to appear (about 5 minutes max).
    id: installWatch
    property int ticks: 0
    interval: 3000
    repeat: true
    onTriggered: {
      ticks++
      root.poll()
      if (root.status.rcloneInstalled || ticks > 100) running = false
    }
  }
}
