import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

Panel {
  id: root
  moduleName: "bertineer.omarclone"
  ipcTarget: "bertineer.omarclone"
  manageIpc: false

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  readonly property color foreground: bar ? bar.foreground : Commons.Color.foreground
  readonly property color urgent: bar ? bar.urgent : Commons.Color.urgent
  readonly property color dim: Qt.darker(foreground, 1.55)
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family

  readonly property var status: svc.status
  readonly property var tally: Model.counts(status)
  // For `omarchy agent look plugin --set previewState=alert`.
  property string previewState: ""
  readonly property string barState: previewState !== "" ? previewState : svc.barState

  // list | wizard
  property string view: "list"
  property string expanded: ""
  property int cursorIndex: -1

  // confirm dialog: "" | "delete" | "unmount"
  property string confirmKind: ""
  property string confirmRemote: ""

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  Service {
    id: svc
    settings: root.settings
    panelOpen: root.opened
    strings: strings
  }

  onOpenedChanged: if (opened) {
    svc.poll()
    if (view === "wizard" && (wizard.phase === "done" || wizard.phase === "error")) view = "list"
    Qt.callLater(function() { if (panel.loadedContent) panel.loadedContent.forceActiveFocus() })
  }

  Connections {
    target: svc
    function onActionDone(action, remote, ok, code) {
      if (!ok && action === "unmount" && code === "uploads-pending") {
        root.confirmRemote = remote
        root.confirmKind = "unmount"
      }
    }
  }

  function remoteAt(i) {
    return i >= 0 && i < status.remotes.length ? status.remotes[i] : null
  }

  function toggleMount(r) {
    if (!r || !r.mountable || svc.busy) return
    if (r.enabled) svc.unmount(r.name, false)
    else svc.mount(r.name)
  }

  function openAdd() {
    wizard.startAdd()
    view = "wizard"
  }

  function openSignin(name) {
    wizard.startSignin(name)
    view = "wizard"
  }

  function stateColor(state) {
    return Model.isAlert(state) ? root.urgent : root.dim
  }

  function rowDetail(r) {
    var parts = [r.type, strings.t(Model.stateKey(r.state))]
    if (r.mounted && r.cacheBytes > 0) parts.push(strings.t("row.cache").arg(Model.formatBytes(r.cacheBytes, Commons.I18n.formatNumber)))
    var waiting = r.uploadsInProgress + r.uploadsQueued
    if (waiting > 0) parts.push(strings.tn("row.uploads", waiting).arg(Commons.I18n.formatNumber(waiting)))
    return parts.join(" · ")
  }

  function heroMeta() {
    if (!svc.loaded) return ""
    if (!status.rcloneInstalled) return strings.t("hero.notInstalled")
    if (!status.daemon && status.remotes.length > 0 && !status.serviceInstalled) return strings.t("hero.setup")
    if (status.remotes.length === 0) return strings.t("hero.noRemotes")
    if (tally.alerts > 0) return strings.tn("hero.alerts", tally.alerts).arg(Commons.I18n.formatNumber(tally.alerts))
    if (tally.uploads > 0) return strings.tn("hero.uploading", tally.uploads).arg(Commons.I18n.formatNumber(tally.uploads))
    return strings.tn("hero.summary", tally.remotes).arg(Commons.I18n.formatNumber(tally.mounted)).arg(Commons.I18n.formatNumber(tally.remotes))
  }

  function barTooltip() {
    if (barState === "not-installed") return strings.t("tooltip.notInstalled")
    if (barState === "alert") return strings.t("tooltip.alert")
    if (barState === "uploading") return strings.t("tooltip.uploading")
    if (barState === "ok") return strings.t("tooltip.ok").arg(Commons.I18n.formatNumber(tally.mounted))
    return strings.t("tooltip.idle")
  }

  function fileTimeText(seconds) {
    if (!seconds) return strings.t("row.never")
    return Qt.formatDateTime(new Date(seconds * 1000), Qt.locale(Commons.I18n.formatLocale).timeFormat(Locale.ShortFormat))
  }

  ShellIpc {
    target: root.ipcTarget
    function toggle(): void { root.toggle() }
    function open(): void { root.open() }
    function close(): void { root.close() }
    function refresh(): string { svc.poll(); svc.refreshAllMounted(); return "ok" }
    function state(): string { return root.barState }
  }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: Model.barGlyph(root.barState)
    active: root.barState === "alert"
    dimmed: root.barState === "idle" || root.barState === "not-installed"
    tooltipText: root.barTooltip()
    onPressed: function(b) {
      if (b === Qt.RightButton) { svc.poll(); svc.refreshAllMounted() }
      else root.toggle()
    }
  }

  // ---------------------------------------------------------------- wizard

  // rclone's own configuration, driven over its API: a form for the backend's
  // options, then whatever questions rclone asks (2FA codes, browser sign-in,
  // drive pickers), answered here. Works for every backend rclone has.
  QtObject {
    id: wizard
    property string mode: "add"        // add | signin
    property string phase: "pick"      // pick | form | question | working | done | error
    property string remote: ""
    property string nameInput: ""
    property string providerName: ""
    property var providers: []
    property var values: ({})
    property bool showAdvanced: false
    property var question: null
    property string answer: ""
    property string message: ""
    property string error: ""
    // Set once config/create is sent: rclone may already have saved the remote,
    // so a failed or cancelled add must delete it again.
    property bool partial: false
    property string discardName: ""     // cancelled mid-request: delete when rclone replies

    readonly property var provider: {
      for (var i = 0; i < providers.length; i++) if (providers[i].Name === providerName) return providers[i]
      return null
    }
    readonly property var formOptions: Model.visibleOptions(provider, values, showAdvanced)
    readonly property var providerChoices: providers.map(function(p) {
      return { value: p.Name, label: p.Description || p.Name, description: p.Name }
    })

    function startAdd() {
      mode = "add"; phase = "pick"; remote = ""; nameInput = ""; providerName = ""
      values = ({}); showAdvanced = false; question = null; answer = ""; message = ""; error = ""; partial = false
      if (providers.length === 0) svc.rcCall("providers", "config/providers", {})
    }

    function startSignin(name) {
      mode = "signin"; remote = name; phase = "working"; question = null; answer = ""; message = ""; error = ""; partial = false
      svc.rcCall("signin", "config/update", { name: name, parameters: {}, opt: { nonInteractive: true } })
    }

    function nameError() {
      if (nameInput === "") return ""
      if (!Model.validRemoteName(nameInput)) return strings.t("wizard.nameInvalid")
      for (var i = 0; i < status.remotes.length; i++) if (status.remotes[i].name === nameInput) return strings.t("wizard.nameTaken")
      return ""
    }

    function pickNext() {
      if (nameInput === "" || nameError() !== "" || !provider) return
      remote = nameInput
      values = ({})
      phase = "form"
    }

    function setValue(name, value) {
      var next = Object.assign({}, values)
      next[name] = value
      values = next
    }

    function create() {
      var all = Model.visibleOptions(provider, values, true)
      var missing = Model.missingRequired(formOptions, values)
      if (missing.length > 0) {
        error = strings.t("wizard.required").arg(missing.join(", "))
        return
      }
      error = ""
      phase = "working"
      partial = true
      svc.rcCall("create", "config/create", {
        name: remote, type: providerName, parameters: Model.buildParameters(all, values),
        opt: { nonInteractive: true, obscure: true }
      })
    }

    function submitAnswer() {
      if (!question) return
      phase = "working"
      svc.rcCall("step", "config/update", {
        name: remote, parameters: {},
        opt: { nonInteractive: true, continue: true, state: question.state, result: Model.answerText(question.option, answer) }
      })
      answer = ""
    }

    function handle(tag, ok, result, err) {
      if (tag === "providers") {
        if (ok && result && Array.isArray(result.providers)) providers = result.providers
        else error = err
        return
      }
      if (discardName !== "") {
        svc.discardRemote(discardName)
        discardName = ""
        return
      }
      if (!ok) {
        phase = "error"
        error = err
        discard()
        return
      }
      var step = Model.configStep(result)
      if (step.done) {
        phase = "done"
        partial = false
        if (mode === "signin") {
          message = strings.t("wizard.doneSignin").arg(remote)
          svc.remount(remote)
        } else {
          message = strings.t("wizard.doneAdd").arg(remote)
        }
        svc.poll()
        return
      }
      question = step
      var o = step.option || {}
      answer = o.Type === "bool" ? String(o.Default === true || o.Default === "true") : (o.IsPassword ? "" : String(o.Default === undefined || o.Default === null ? "" : o.Default))
      error = step.error
      phase = "question"
    }

    function discard() {
      if (!partial) return
      partial = false
      svc.discardRemote(remote)
    }

    function cancel() {
      if (svc.rcBusy) {
        if (partial) { discardName = remote; partial = false }
        svc.cancelOauth()
      } else {
        discard()
      }
      root.view = "list"
    }
  }

  Connections {
    target: svc
    function onRcReply(tag, ok, result, err) { wizard.handle(tag, ok, result, err) }
  }

  // ---------------------------------------------------------------- panel

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: panel.loadedContent
    contentWidth: panel.fittedContentWidth(Style.space(400))
    contentHeight: panel.fittedContentHeight(panel.loadedContentHeight, Style.space(620))

    content: PanelKeyCatcher {
      id: keys
      implicitHeight: column.implicitHeight
      anchors.fill: parent
      blocked: root.view !== "list" || root.confirmKind !== ""
      onMoveRequested: function(dx, dy) {
        if (dy === 0 || root.status.remotes.length === 0) return
        root.cursorIndex = Math.max(0, Math.min(root.status.remotes.length - 1, root.cursorIndex + dy))
      }
      onActivateRequested: {
        var r = root.remoteAt(root.cursorIndex)
        if (r) root.expanded = root.expanded === r.name ? "" : r.name
      }
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onTextKey: function(t) {
        if (t === "a" || t === "A") root.openAdd()
        else if (t === "r" || t === "R") { svc.poll(); svc.refreshAllMounted() }
        else if (t === " ") root.toggleMount(root.remoteAt(root.cursorIndex))
      }

      Flickable {
        id: flick
        anchors.fill: parent
        contentWidth: width
        contentHeight: column.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        interactive: contentHeight > height
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        Column {
          id: column
          width: flick.width
          spacing: Style.space(12)

          PanelHero {
            width: parent.width
            title: strings.t("title")
            meta: root.heroMeta()
            foreground: root.foreground
            fontFamily: root.fontFamily
            iconOpacity: root.barState === "idle" || root.barState === "not-installed" ? 0.5 : 1
            iconComponent: Component {
              Text {
                textFormat: Text.PlainText
                text: Model.barGlyph(root.barState)
                color: root.barState === "alert" ? root.urgent : root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.display
              }
            }
            trailingControl: Component {
              PanelActionButton {
                visible: root.view === "list" && root.status.rcloneInstalled && root.status.daemon
                iconText: Model.GLYPH.plus
                tooltipText: strings.t("add.button")
                foreground: root.foreground
                fontFamily: root.fontFamily
                onClicked: root.openAdd()
              }
            }
          }

          // Error from the last action
          Text {
            textFormat: Text.PlainText
            visible: root.view === "list" && svc.actionFailed && svc.actionMessage !== "" && root.confirmKind === ""
            width: parent.width
            text: svc.actionMessage
            color: root.urgent
            font.family: root.fontFamily
            font.pixelSize: Style.font.bodySmall
            wrapMode: Text.WordWrap
          }

          // ------------------------------------------------ not installed
          Column {
            visible: root.view === "list" && svc.loaded && !root.status.rcloneInstalled
            width: parent.width
            spacing: Style.space(10)
            Text {
              textFormat: Text.PlainText
              width: parent.width
              text: strings.t("install.help")
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
              wrapMode: Text.WordWrap
            }
            Button {
              text: strings.t("install.button")
              iconText: Model.GLYPH.download
              bordered: true
              foreground: root.foreground
              fontFamily: root.fontFamily
              onClicked: svc.installRclone()
            }
          }

          // ------------------------------------------------ service setup
          Column {
            readonly property bool needsSetup: !root.status.serviceInstalled || !root.status.serviceOurs
            visible: root.view === "list" && svc.loaded && root.status.rcloneInstalled && !root.status.daemon
            width: parent.width
            spacing: Style.space(10)
            Text {
              textFormat: Text.PlainText
              width: parent.width
              text: parent.needsSetup ? strings.t("setup.help") : strings.t("setup.stopped")
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
              wrapMode: Text.WordWrap
            }
            Button {
              text: parent.needsSetup ? strings.t("setup.button") : strings.t("setup.start")
              iconText: Model.GLYPH.cog
              bordered: true
              iconSpinning: svc.busyAction === "setup"
              enabled: !svc.busy
              foreground: root.foreground
              fontFamily: root.fontFamily
              onClicked: svc.setup()
            }
          }

          // ------------------------------------------------ remotes
          Column {
            visible: root.view === "list" && root.status.rcloneInstalled && root.status.daemon
            width: parent.width
            spacing: Style.space(8)

            PanelSectionHeader {
              visible: root.status.remotes.length > 0
              text: strings.t("section.remotes")
              foreground: root.foreground
              fontFamily: root.fontFamily
            }

            Text {
              textFormat: Text.PlainText
              visible: root.status.remotes.length === 0
              width: parent.width
              text: strings.t("noRemotes.help")
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
              wrapMode: Text.WordWrap
            }

            Repeater {
              model: root.status.remotes
              RemoteRow {
                required property var modelData
                required property int index
                width: column.width
                remote: modelData
                rowIndex: index
              }
            }

            Row {
              spacing: Style.space(8)
              topPadding: Style.space(4)
              Button {
                text: strings.t("add.button")
                iconText: Model.GLYPH.plus
                bordered: true
                foreground: root.foreground
                fontFamily: root.fontFamily
                onClicked: root.openAdd()
              }
              Button {
                text: strings.t("add.terminal")
                foreground: root.dim
                fontFamily: root.fontFamily
                onClicked: svc.configInTerminal()
              }
            }
          }

          // ------------------------------------------------ wizard
          WizardView {
            visible: root.view === "wizard"
            width: parent.width
          }
        }
      }

      ConfirmDialog {
        anchors.fill: parent
        z: 10
        opened: root.confirmKind !== ""
        message: root.confirmKind === "delete"
          ? strings.t("confirm.delete").arg(root.confirmRemote)
          : strings.t("confirm.unmount").arg(root.confirmRemote)
        confirmText: root.confirmKind === "delete" ? strings.t("confirm.deleteButton") : strings.t("action.unmountAnyway")
        fontFamily: root.fontFamily
        onCanceled: root.confirmKind = ""
        onConfirmed: {
          if (root.confirmKind === "delete") svc.deleteRemote(root.confirmRemote)
          else svc.unmount(root.confirmRemote, true)
          root.confirmKind = ""
        }
      }
    }
  }

  // ---------------------------------------------------------------- rows

  component RemoteRow: CursorSurface {
    id: row
    property var remote: null
    property int rowIndex: 0
    readonly property bool isExpanded: root.expanded === (remote ? remote.name : "")
    readonly property bool rowBusy: svc.busy && svc.busyRemote === (remote ? remote.name : "")

    hasCursor: root.cursorIndex === rowIndex
    foreground: root.foreground
    implicitHeight: rowColumn.implicitHeight + Style.spacing.rowPaddingX

    MouseArea {
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onEntered: root.cursorIndex = row.rowIndex
      onClicked: root.expanded = row.isExpanded ? "" : row.remote.name
    }

    ColumnLayout {
      id: rowColumn
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      anchors.leftMargin: Style.space(10)
      anchors.rightMargin: Style.space(10)
      spacing: Style.space(6)

      RowLayout {
        Layout.fillWidth: true
        spacing: Style.space(8)

        Text {
          textFormat: Text.PlainText
          text: Model.isAlert(row.remote.state) ? Model.GLYPH.cloudAlert : (row.remote.mounted ? Model.GLYPH.cloud : Model.GLYPH.cloudOff)
          color: Model.isAlert(row.remote.state) ? root.urgent : (row.remote.mounted ? root.foreground : root.dim)
          font.family: root.fontFamily
          font.pixelSize: Style.font.icon
          Layout.alignment: Qt.AlignVCenter
        }

        ColumnLayout {
          Layout.fillWidth: true
          spacing: Style.space(1)
          Text {
            textFormat: Text.PlainText
            Layout.fillWidth: true
            text: row.remote.name
            color: root.foreground
            font.family: root.fontFamily
            font.pixelSize: Style.font.body
            elide: Text.ElideRight
          }
          Text {
            textFormat: Text.PlainText
            Layout.fillWidth: true
            text: root.rowDetail(row.remote)
            color: root.stateColor(row.remote.state)
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            elide: Text.ElideRight
          }
        }

        Repeater {
          model: Model.rowActions(row.remote)
          PanelActionButton {
            required property string modelData
            iconText: modelData === "signin" ? Model.GLYPH.signin : (modelData === "refresh" ? Model.GLYPH.refresh : Model.GLYPH.folder)
            tooltipText: strings.t("action." + modelData)
            foreground: modelData === "signin" ? root.urgent : root.foreground
            fontFamily: root.fontFamily
            enabled: !svc.busy
            Layout.alignment: Qt.AlignVCenter
            onClicked: {
              if (modelData === "signin") root.openSignin(row.remote.name)
              else if (modelData === "refresh") svc.refreshRemote(row.remote.name)
              else svc.openFolder(row.remote.mountPoint)
            }
          }
        }

        ToggleSwitch {
          visible: row.remote.mountable
          checked: row.remote.enabled
          busy: row.rowBusy && (svc.busyAction === "mount" || svc.busyAction === "unmount")
          foreground: root.foreground
          Layout.alignment: Qt.AlignVCenter
          onToggled: root.toggleMount(row.remote)
        }
      }

      // Details
      ColumnLayout {
        visible: row.isExpanded
        Layout.fillWidth: true
        spacing: Style.space(4)

        DetailText { text: strings.t("row.folder") + ": " + (row.remote.mountPoint || "—") }
        DetailText {
          visible: row.remote.mounted
          text: strings.t("row.lastChecked") + ": " + root.fileTimeText(row.remote.lastOk)
        }
        DetailText {
          visible: (row.remote.lastError !== "" || row.remote.mountError !== "") && Model.isAlert(row.remote.state)
          text: strings.t("row.problem") + ": " + (row.remote.mountError || row.remote.lastError)
          color: root.urgent
        }

        Flow {
          Layout.fillWidth: true
          spacing: Style.space(6)
          Button {
            visible: row.remote.mountable && row.remote.state !== "unmountable"
            text: strings.t("action.signin")
            iconText: Model.GLYPH.signin
            bordered: true
            foreground: root.foreground
            fontFamily: root.fontFamily
            fontSize: Style.font.bodySmall
            onClicked: root.openSignin(row.remote.name)
          }
          Button {
            text: strings.t("action.signinTerminal")
            foreground: root.dim
            fontFamily: root.fontFamily
            fontSize: Style.font.bodySmall
            onClicked: svc.reconnectInTerminal(row.remote.name)
          }
          Button {
            visible: row.remote.mounted || Model.isAlert(row.remote.state)
            text: row.remote.mounted ? strings.t("action.refresh") : strings.t("action.retry")
            iconText: Model.GLYPH.refresh
            foreground: root.foreground
            fontFamily: root.fontFamily
            fontSize: Style.font.bodySmall
            enabled: !svc.busy
            onClicked: row.remote.mounted ? svc.refreshRemote(row.remote.name) : svc.mount(row.remote.name)
          }
          Button {
            text: strings.t("action.delete")
            foreground: root.dim
            fontFamily: root.fontFamily
            fontSize: Style.font.bodySmall
            enabled: !svc.busy
            onClicked: {
              root.confirmRemote = row.remote.name
              root.confirmKind = "delete"
            }
          }
        }
      }
    }
  }

  component DetailText: Text {
    textFormat: Text.PlainText
    Layout.fillWidth: true
    color: root.dim
    font.family: root.fontFamily
    font.pixelSize: Style.font.caption
    wrapMode: Text.WrapAnywhere
  }

  // ---------------------------------------------------------------- wizard view

  component WizardView: Column {
    spacing: Style.space(10)

    Text {
      textFormat: Text.PlainText
      width: parent.width
      text: wizard.mode === "signin" ? strings.t("wizard.signinTitle").arg(wizard.remote) : strings.t("wizard.addTitle")
      color: root.foreground
      font.family: root.fontFamily
      font.pixelSize: Style.font.subtitle
      font.bold: true
      wrapMode: Text.WordWrap
    }

    // Step 1: name + provider
    Column {
      visible: wizard.phase === "pick"
      width: parent.width
      spacing: Style.space(8)

      FieldLabel { text: strings.t("wizard.name") }
      TextField {
        width: parent.width
        text: wizard.nameInput
        foreground: root.foreground
        placeholderText: "iCloud"
        onTextEdited: wizard.nameInput = text
        onAccepted: wizard.pickNext()
      }
      FieldHelp { text: wizard.nameError() !== "" ? wizard.nameError() : strings.t("wizard.nameHelp"); color: wizard.nameError() !== "" ? root.urgent : root.dim }

      FieldLabel { text: strings.t("wizard.provider") }
      FieldHelp { visible: wizard.providers.length === 0; text: strings.t("wizard.loadingProviders") }
      SearchableDropdown {
        visible: wizard.providers.length > 0
        width: parent.width
        showLabel: false
        options: wizard.providerChoices
        value: wizard.providerName
        placeholderText: strings.t("wizard.providerSearch")
        fontFamily: root.fontFamily
        onChanged: function(v) { wizard.providerName = v }
      }

      WizardButtons {
        nextText: strings.t("wizard.next")
        nextEnabled: wizard.nameInput !== "" && wizard.nameError() === "" && wizard.provider !== null
        onNext: wizard.pickNext()
      }
    }

    // Step 2: the backend's options
    Column {
      visible: wizard.phase === "form"
      width: parent.width
      spacing: Style.space(8)

      Repeater {
        model: wizard.phase === "form" ? wizard.formOptions : []
        OptionField {
          required property var modelData
          width: parent.width
          option: modelData
          value: wizard.values[modelData.Name] !== undefined ? wizard.values[modelData.Name] : String(modelData.Default || "")
          onEdited: function(v) { wizard.setValue(modelData.Name, v) }
        }
      }

      Toggle {
        width: parent.width
        label: strings.t("wizard.showAdvanced")
        checked: wizard.showAdvanced
        foreground: root.foreground
        fontFamily: root.fontFamily
        onClicked: wizard.showAdvanced = !wizard.showAdvanced
      }

      FieldHelp { visible: wizard.error !== ""; text: wizard.error; color: root.urgent }

      WizardButtons {
        nextText: strings.t("wizard.create")
        showBack: true
        onBack: wizard.phase = "pick"
        onNext: wizard.create()
      }
    }

    // Step 3: rclone's questions (2FA code, browser sign-in, drive picker…)
    Column {
      visible: wizard.phase === "question" && wizard.question !== null
      width: parent.width
      spacing: Style.space(8)

      OptionField {
        width: parent.width
        option: wizard.question ? wizard.question.option : null
        value: wizard.answer
        onEdited: function(v) { wizard.answer = v }
        onSubmitted: wizard.submitAnswer()
      }

      FieldHelp { visible: wizard.error !== ""; text: wizard.error; color: root.urgent }

      WizardButtons {
        nextText: strings.t("wizard.next")
        onNext: wizard.submitAnswer()
      }
    }

    // Working / waiting on a browser
    Column {
      visible: wizard.phase === "working"
      width: parent.width
      spacing: Style.space(8)
      FieldHelp { text: svc.oauthUrl !== "" ? strings.t("wizard.browser") : strings.t("wizard.working"); color: root.foreground }
      Button {
        visible: svc.oauthUrl !== ""
        text: strings.t("wizard.browserOpen")
        foreground: root.foreground
        fontFamily: root.fontFamily
        onClicked: Qt.openUrlExternally(svc.oauthUrl)
      }
      WizardButtons { showNext: false }
    }

    // Done / failed
    Column {
      visible: wizard.phase === "done" || wizard.phase === "error"
      width: parent.width
      spacing: Style.space(8)
      FieldHelp {
        text: wizard.phase === "done" ? wizard.message : strings.t("wizard.failed").arg(wizard.error)
        color: wizard.phase === "done" ? root.foreground : root.urgent
      }
      Row {
        spacing: Style.space(8)
        Button {
          visible: wizard.phase === "done" && wizard.mode === "add" && Model.validRemoteName(wizard.remote)
          text: strings.t("wizard.mountNow")
          bordered: true
          foreground: root.foreground
          fontFamily: root.fontFamily
          onClicked: { svc.mount(wizard.remote); root.view = "list" }
        }
        Button {
          visible: wizard.phase === "error" && wizard.mode === "signin"
          text: strings.t("action.signinTerminal")
          foreground: root.foreground
          fontFamily: root.fontFamily
          onClicked: { svc.reconnectInTerminal(wizard.remote); root.view = "list" }
        }
        Button {
          text: strings.t("wizard.close")
          foreground: root.dim
          fontFamily: root.fontFamily
          onClicked: root.view = "list"
        }
      }
    }
  }

  component WizardButtons: Row {
    property string nextText: ""
    property bool nextEnabled: true
    property bool showNext: true
    property bool showBack: false
    signal next()
    signal back()
    spacing: Style.space(8)
    topPadding: Style.space(4)
    Button {
      visible: parent.showNext
      text: parent.nextText
      bordered: true
      enabled: parent.nextEnabled && !svc.rcBusy
      foreground: root.foreground
      fontFamily: root.fontFamily
      onClicked: parent.next()
    }
    Button {
      visible: parent.showBack
      text: strings.t("wizard.back")
      foreground: root.foreground
      fontFamily: root.fontFamily
      onClicked: parent.back()
    }
    Button {
      text: strings.t("wizard.cancel")
      foreground: root.dim
      fontFamily: root.fontFamily
      onClicked: wizard.cancel()
    }
  }

  component FieldLabel: Text {
    textFormat: Text.PlainText
    width: parent ? parent.width : 0
    color: root.foreground
    font.family: root.fontFamily
    font.pixelSize: Style.font.bodySmall
    font.bold: true
    wrapMode: Text.WordWrap
  }

  component FieldHelp: Text {
    textFormat: Text.PlainText
    width: parent ? parent.width : 0
    color: root.dim
    font.family: root.fontFamily
    font.pixelSize: Style.font.caption
    wrapMode: Text.WordWrap
  }

  // One rclone option, rendered from its own description: free text,
  // password, yes/no, a fixed choice, or suggestions plus a custom value.
  component OptionField: Column {
    id: field
    property var option: null
    property string value: ""
    signal edited(string value)
    signal submitted()
    readonly property string kind: Model.fieldKind(option)
    readonly property var choices: Model.examplesFor(option, wizard.values)
    spacing: Style.space(4)

    FieldLabel {
      text: field.option ? String(field.option.Name || "") + (field.option.Required ? " *" : "") : ""
      visible: field.option !== null && String(field.option.Name || "").indexOf("config_") !== 0
    }
    FieldHelp {
      text: field.option ? String(field.option.Help || "") : ""
      visible: text !== ""
      maximumLineCount: 6
      elide: Text.ElideRight
    }

    TextField {
      visible: field.kind === "text" || field.kind === "password" || (field.kind === "suggest" && field.choices.map(function(c) { return c.value }).indexOf(field.value) === -1)
      width: parent.width
      text: field.value
      password: field.kind === "password" || (field.option && field.option.IsPassword === true)
      foreground: root.foreground
      onTextEdited: field.edited(text)
      onAccepted: field.submitted()
    }

    Dropdown {
      visible: (field.kind === "choice" || field.kind === "suggest") && field.choices.length > 0
      width: parent.width
      showLabel: false
      fontFamily: root.fontFamily
      options: field.kind === "suggest" ? field.choices.concat([{ value: "__custom__", label: strings.t("wizard.custom") }]) : field.choices
      value: field.choices.map(function(c) { return c.value }).indexOf(field.value) !== -1 ? field.value : (field.kind === "suggest" ? "__custom__" : field.value)
      onChanged: function(v) { field.edited(v === "__custom__" ? "" : v) }
    }

    Row {
      visible: field.kind === "bool"
      spacing: Style.space(8)
      Button {
        text: strings.t("wizard.yes")
        selected: field.value === "true"
        bordered: true
        foreground: root.foreground
        fontFamily: root.fontFamily
        onClicked: field.edited("true")
      }
      Button {
        text: strings.t("wizard.no")
        selected: field.value !== "true"
        bordered: true
        foreground: root.foreground
        fontFamily: root.fontFamily
        onClicked: field.edited("false")
      }
    }
  }
}
