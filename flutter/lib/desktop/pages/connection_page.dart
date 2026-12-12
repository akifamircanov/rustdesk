// main window right pane

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common/widgets/connection_page_title.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/widgets/popup_menu.dart';
import 'package:flutter_hbb/models/state_model.dart';
import 'package:get/get.dart';
import 'package:url_launcher/url_launcher_string.dart';
import 'package:window_manager/window_manager.dart';
import 'package:flutter_hbb/models/peer_model.dart';
import 'package:flutter_hbb/models/peer_tab_model.dart';

import '../../common.dart';
import '../../common/formatter/id_formatter.dart';
import '../../common/widgets/peer_tab_page.dart';
import '../../common/widgets/autocomplete.dart';
import '../../models/platform_model.dart';
import '../../desktop/widgets/material_mod_popup_menu.dart' as mod_menu;
import '../windows_sandbox.dart';

class OnlineStatusWidget extends StatefulWidget {
  const OnlineStatusWidget({Key? key, this.onSvcStatusChanged})
      : super(key: key);

  final VoidCallback? onSvcStatusChanged;

  @override
  State<OnlineStatusWidget> createState() => _OnlineStatusWidgetState();
}

/// State for the connection page.
class _OnlineStatusWidgetState extends State<OnlineStatusWidget> {
  final _svcStopped = Get.find<RxBool>(tag: 'stop-service');
  final _svcIsUsingPublicServer = true.obs;
  Timer? _updateTimer;

  double get em => 14.0;
  double? get height => bind.isIncomingOnly() ? null : em * 3;

  void onUsePublicServerGuide() {
    const url = "https://rustdesk.com/pricing";
    canLaunchUrlString(url).then((can) {
      if (can) {
        launchUrlString(url);
      }
    });
  }

  @override
  void initState() {
    super.initState();
    _updateTimer = periodic_immediate(Duration(seconds: 1), () async {
      updateStatus();
    });
  }

  @override
  void dispose() {
    _updateTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isIncomingOnly = bind.isIncomingOnly();
    startServiceWidget() => Offstage(
          offstage: !_svcStopped.value,
          child: InkWell(
                  onTap: () async {
                    await start_service(true);
                  },
                  child: Text(translate("Start service"),
                      style: TextStyle(
                          decoration: TextDecoration.underline, fontSize: em)))
              .marginOnly(left: em),
        );

    setupServerWidget() => Flexible(
          child: Offstage(
            offstage: !(!_svcStopped.value &&
                stateGlobal.svcStatus.value == SvcStatus.ready &&
                _svcIsUsingPublicServer.value),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Text(', ', style: TextStyle(fontSize: em)),
                Flexible(
                  child: InkWell(
                    onTap: onUsePublicServerGuide,
                    child: Row(
                      children: [
                        Flexible(
                          child: Text(
                            translate('setup_server_tip'),
                            style: TextStyle(
                                decoration: TextDecoration.underline,
                                fontSize: em),
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              ],
            ),
          ),
        );

    basicWidget() => Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Container(
              height: 8,
              width: 8,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(4),
                color: _svcStopped.value ||
                        stateGlobal.svcStatus.value == SvcStatus.connecting
                    ? kColorWarn
                    : (stateGlobal.svcStatus.value == SvcStatus.ready
                        ? Color.fromARGB(255, 50, 190, 166)
                        : Color.fromARGB(255, 224, 79, 95)),
              ),
            ).marginSymmetric(horizontal: em),
            Container(
              width: isIncomingOnly ? 226 : null,
              child: _buildConnStatusMsg(),
            ),
            // stop
            if (!isIncomingOnly) startServiceWidget(),
            // ready && public
            // No need to show the guide if is custom client.
            if (!isIncomingOnly) setupServerWidget(),
          ],
        );

    return Container(
      height: height,
      child: Obx(() => isIncomingOnly
          ? Column(
              children: [
                basicWidget(),
                Align(
                        child: startServiceWidget(),
                        alignment: Alignment.centerLeft)
                    .marginOnly(top: 2.0, left: 22.0),
              ],
            )
          : basicWidget()),
    ).paddingOnly(right: isIncomingOnly ? 8 : 0);
  }

  _buildConnStatusMsg() {
    widget.onSvcStatusChanged?.call();
    return Text(
      _svcStopped.value
          ? translate("Service is not running")
          : stateGlobal.svcStatus.value == SvcStatus.connecting
              ? translate("connecting_status")
              : stateGlobal.svcStatus.value == SvcStatus.notReady
                  ? translate("not_ready_status")
                  : translate('Ready'),
      style: TextStyle(fontSize: em),
    );
  }

  updateStatus() async {
    final status =
        jsonDecode(await bind.mainGetConnectStatus()) as Map<String, dynamic>;
    final statusNum = status['status_num'] as int;
    if (statusNum == 0) {
      stateGlobal.svcStatus.value = SvcStatus.connecting;
    } else if (statusNum == -1) {
      stateGlobal.svcStatus.value = SvcStatus.notReady;
    } else if (statusNum == 1) {
      stateGlobal.svcStatus.value = SvcStatus.ready;
    } else {
      stateGlobal.svcStatus.value = SvcStatus.notReady;
    }
    _svcIsUsingPublicServer.value = await bind.mainIsUsingPublicServer();
    try {
      stateGlobal.videoConnCount.value = status['video_conn_count'] as int;
    } catch (_) {}
  }
}

/// Connection page for connecting to a remote peer.
class ConnectionPage extends StatefulWidget {
  const ConnectionPage({
    Key? key,
    this.devicePanel,
    this.openSettings,
    this.openAbout,
  }) : super(key: key);

  final Widget? devicePanel;
  final VoidCallback? openSettings;
  final VoidCallback? openAbout;

  @override
  State<ConnectionPage> createState() => _ConnectionPageState();
}

/// State for the connection page.
class _ConnectionPageState extends State<ConnectionPage>
    with SingleTickerProviderStateMixin, WindowListener {
  /// Controller for the id input bar.
  final _idController = IDTextEditingController();
  final _peerTabs = GlobalKey<PeerTabPageState>();
  bool _showDashboard = true;
  int _connectionMode = 0;

  final RxBool _idInputFocused = false.obs;
  final FocusNode _idFocusNode = FocusNode();
  final TextEditingController _idEditingController = TextEditingController();

  String selectedConnectionType = 'Connect';

  bool isWindowMinimized = false;

  final AllPeersLoader _allPeersLoader = AllPeersLoader();

  // https://github.com/flutter/flutter/issues/157244
  Iterable<Peer> _autocompleteOpts = [];

  final _menuOpen = false.obs;

  @override
  void initState() {
    super.initState();
    _allPeersLoader.init(setState);
    _idFocusNode.addListener(onFocusChanged);
    if (_idController.text.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        final lastRemoteId = await bind.mainGetLastRemoteId();
        if (lastRemoteId != _idController.id) {
          setState(() {
            _idController.id = lastRemoteId;
          });
        }
      });
    }
    Get.put<TextEditingController>(_idEditingController);
    Get.put<IDTextEditingController>(_idController);
    windowManager.addListener(this);
  }

  @override
  void dispose() {
    _idController.dispose();
    windowManager.removeListener(this);
    _allPeersLoader.clear();
    _idFocusNode.removeListener(onFocusChanged);
    _idFocusNode.dispose();
    _idEditingController.dispose();
    if (Get.isRegistered<IDTextEditingController>()) {
      Get.delete<IDTextEditingController>();
    }
    if (Get.isRegistered<TextEditingController>()) {
      Get.delete<TextEditingController>();
    }
    super.dispose();
  }

  @override
  void onWindowEvent(String eventName) {
    super.onWindowEvent(eventName);
    if (eventName == 'minimize') {
      isWindowMinimized = true;
    } else if (eventName == 'maximize' || eventName == 'restore') {
      if (isWindowMinimized && isWindows) {
        // windows can't update when minimized.
        Get.forceAppUpdate();
      }
      isWindowMinimized = false;
    }
  }

  @override
  void onWindowEnterFullScreen() {
    // Remove edge border by setting the value to zero.
    stateGlobal.resizeEdgeSize.value = 0;
  }

  @override
  void onWindowLeaveFullScreen() {
    // Restore edge border to default edge size.
    stateGlobal.resizeEdgeSize.value = stateGlobal.isMaximized.isTrue
        ? kMaximizeEdgeSize
        : windowResizeEdgeSize;
  }

  @override
  void onWindowClose() {
    super.onWindowClose();
    bind.mainOnMainWindowClose();
  }

  void onFocusChanged() {
    _idInputFocused.value = _idFocusNode.hasFocus;
    if (_idFocusNode.hasFocus) {
      if (_allPeersLoader.needLoad) {
        _allPeersLoader.getAllPeers();
      }

      final textLength = _idEditingController.value.text.length;
      // Select all to facilitate removing text, just following the behavior of address input of chrome.
      _idEditingController.selection =
          TextSelection(baseOffset: 0, extentOffset: textLength);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.devicePanel != null) return _buildDashboard(context);
    final isOutgoingOnly = bind.isOutgoingOnly();
    return Column(
      children: [
        Expanded(
            child: Column(
          children: [
            Row(
              children: [
                Flexible(child: _buildRemoteIDTextField(context)),
              ],
            ).marginOnly(top: 22),
            SizedBox(height: 12),
            Divider().paddingOnly(right: 12),
            Expanded(child: PeerTabPage()),
          ],
        ).paddingOnly(left: 12.0)),
        if (!isOutgoingOnly) const Divider(height: 1),
        if (!isOutgoingOnly) OnlineStatusWidget()
      ],
    );
  }

  Widget _buildDashboard(BuildContext context) {
    final model = gFFI.peerTabModel;
    return LayoutBuilder(builder: (context, constraints) {
      final wide = constraints.maxWidth >= 900;
      Widget navigation(IconData icon, String label, VoidCallback action,
          {bool selected = false}) {
        final foreground =
            selected ? const Color(0xFF211508) : const Color(0xFFF0E4D1);
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Tooltip(
            message: translate(label),
            child: Material(
              color: Colors.transparent,
              child: Ink(
                decoration: selected ? _goldDecoration(16) : null,
                child: ListTile(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                  leading: Icon(icon, color: foreground),
                  title: wide
                      ? Text(translate(label),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: foreground,
                            fontWeight:
                                selected ? FontWeight.w700 : FontWeight.w400,
                          ))
                      : null,
                  onTap: action,
                ),
              ),
            ),
          ),
        );
      }

      Future<void> openPeers(int index) async {
        final tabs = _peerTabs.currentState;
        if (tabs == null || isOptionFixed(kOptionPeerTabIndex)) return;
        setState(() => _showDashboard = false);
        await tabs.handleTabSelection(index);
        await bind.setLocalFlutterOption(
            k: kOptionPeerTabIndex, v: index.toString());
      }

      return Row(
        children: [
          Container(
            width: wide ? 260 : 64,
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF151008), Color(0xFF0D0A07)],
              ),
            ),
            child: CustomPaint(
              painter: wide ? const _DashboardRibbons() : null,
              child: AnimatedBuilder(
                animation: model,
                builder: (context, _) => ListView(
                  padding: const EdgeInsets.all(8),
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 9, bottom: 58),
                      child: wide
                          ? loadLogo()
                          : const Icon(Icons.desktop_windows,
                              color: MyTheme.accent),
                    ),
                    navigation(Icons.home_outlined, 'Home', () {
                      setState(() => _showDashboard = true);
                      if (!isOptionFixed(kOptionPeerTabIndex) &&
                          model.visibleEnabledOrderedIndexs.contains(0)) {
                        _peerTabs.currentState?.handleTabSelection(0);
                      }
                    }, selected: _showDashboard),
                    for (final entry in const [
                      (0, Icons.devices_outlined),
                      (1, Icons.star_border),
                      (3, Icons.contacts_outlined),
                    ])
                      if (model.visibleEnabledOrderedIndexs.contains(entry.$1))
                        navigation(
                          entry.$2,
                          PeerTabModel.tabNames[entry.$1],
                          () => openPeers(entry.$1),
                          selected:
                              !_showDashboard && model.currentTab == entry.$1,
                        ),
                    if (canLaunchWindowsSandbox)
                      navigation(Icons.layers_outlined, 'Windows Sandbox',
                          () async {
                        try {
                          await launchWindowsSandbox();
                        } on FileSystemException catch (error) {
                          if (mounted) showToast(error.message);
                        } on ProcessException catch (error) {
                          if (mounted) showToast(error.message);
                        }
                      }),
                    if (!bind.isDisableSettings() &&
                        widget.openSettings != null)
                      navigation(Icons.settings_outlined, 'Settings',
                          widget.openSettings!),
                    if (!bind.isDisableSettings() && widget.openAbout != null)
                      navigation(
                          Icons.info_outline, 'About', widget.openAbout!),
                  ],
                ),
              ),
            ),
          ),
          Expanded(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                  17, wide && constraints.maxHeight >= 750 ? 60 : 16, 16, 0),
              child: Column(
                children: [
                  if (_showDashboard)
                    ConstrainedBox(
                      constraints: BoxConstraints(
                          maxHeight: constraints.maxHeight * 0.67),
                      child: SingleChildScrollView(
                        child: SizedBox(
                          height: min(388.0, constraints.maxHeight * 0.56),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(
                                flex: 3,
                                child: _dashboardCard(widget.devicePanel!),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                flex: 5,
                                child: _buildRemoteIDTextField(context),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  if (_showDashboard) const SizedBox(height: 16),
                  Expanded(
                    child: _dashboardCard(Padding(
                      padding: const EdgeInsets.all(8),
                      child: Column(
                        children: [
                          if (_showDashboard && model.currentTab == 0)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(12, 7, 12, 8),
                              child: Row(
                                children: [
                                  const Icon(Icons.access_time,
                                      color: MyTheme.accent),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(translate('Recent sessions'),
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleLarge
                                            ?.copyWith(
                                                fontWeight: FontWeight.w700)),
                                  ),
                                  TextButton.icon(
                                    onPressed: () => openPeers(0),
                                    icon: const Icon(Icons.arrow_forward,
                                        size: 17, color: MyTheme.accent),
                                    label: Text(translate('View all')),
                                  ),
                                ],
                              ),
                            ),
                          Expanded(
                            child: PeerTabPage(
                              key: _peerTabs,
                              dashboard: true,
                              compactRecent: _showDashboard,
                            ),
                          ),
                        ],
                      ),
                    )),
                  ),
                  const SizedBox(height: 18),
                  Container(
                    constraints: const BoxConstraints(minHeight: 58),
                    decoration: const BoxDecoration(
                      border: Border(top: BorderSide(color: Color(0xFF443525))),
                    ),
                    child: Row(
                      children: [
                        Expanded(child: OnlineStatusWidget()),
                        _languageMenu(),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    });
  }

  Future<void> _saveContact() async {
    final id = _idController.id;
    if (id.isEmpty) {
      _idFocusNode.requestFocus();
      return;
    }

    String name = '';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(translate('Add to Favorites')),
        content: TextField(
          autofocus: true,
          decoration: InputDecoration(labelText: translate('Name')),
          onChanged: (value) => name = value,
          onSubmitted: (_) => Navigator.of(context).pop(true),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(translate('Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(translate('Save')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    if (name.trim().isNotEmpty) {
      await bind.mainSetPeerAlias(id: id, alias: name.trim());
    }
    final favorites = (await bind.mainGetFav()).toList();
    if (!favorites.contains(id)) {
      await bind.mainStoreFav(favs: [...favorites, id]);
    }
    if (mounted) showToast(translate('Successful'));
  }

  Widget _languageMenu() {
    const languages = {
      'az': 'Azərbaycan dili',
      'ru': 'Русский',
      'en': 'English'
    };
    final current = bind.mainGetLocalOption(key: kCommConfKeyLang);
    return PopupMenuButton<String>(
      enabled: !isOptionFixed(kCommConfKeyLang),
      tooltip: translate('Language'),
      initialValue: current,
      onSelected: (language) async {
        await bind.mainSetLocalOption(key: kCommConfKeyLang, value: language);
        await reloadAllWindows();
        bind.mainChangeLanguage(lang: language);
      },
      itemBuilder: (_) => [
        for (final language in languages.entries)
          PopupMenuItem(value: language.key, child: Text(language.value)),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        child: Row(
          children: [
            const Icon(Icons.language, size: 18),
            if (languages.containsKey(current)) ...[
              const SizedBox(width: 6),
              Text(current.toUpperCase()),
            ],
            const Icon(Icons.expand_more, size: 16),
          ],
        ),
      ),
    );
  }

  void _connectDashboardMode() {
    switch (_connectionMode) {
      case 1:
        onConnect(isFileTransfer: true);
        return;
      case 2:
        if (!isTerminalMenuHidden()) onConnect(isTerminal: true);
        return;
      case 3:
        if (!isTcpTunnelingMenuHidden()) onConnect(isTcpTunneling: true);
        return;
      default:
        onConnect();
    }
  }

  Widget _connectionModes() {
    final modes = [
      (0, Icons.desktop_windows, 'Remote desktop'),
      (1, Icons.folder_outlined, 'File transfer'),
      if (!isTerminalMenuHidden()) (2, Icons.terminal, 'Terminal'),
      if (!isTcpTunnelingMenuHidden()) (3, Icons.lock_outline, 'TCP tunnel'),
    ];
    return Row(
      children: [
        for (final mode in modes)
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: Semantics(
                selected: _connectionMode == mode.$1,
                button: true,
                child: Material(
                  color: Colors.transparent,
                  child: Ink(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: _connectionMode == mode.$1
                            ? const [Color(0xFF59401E), Color(0xFF1F1409)]
                            : const [Color(0xFF2D2319), Color(0xFF1A130D)],
                      ),
                      borderRadius: BorderRadius.circular(13),
                      border: Border.all(
                        color: _connectionMode == mode.$1
                            ? const Color(0xFFF4BF65)
                            : const Color(0xFF544330),
                      ),
                    ),
                    child: Tooltip(
                      message: translate(mode.$3),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(13),
                        onTap: () => setState(() => _connectionMode = mode.$1),
                        child: SizedBox(
                          height: 73,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(mode.$2, size: 24, color: MyTheme.accent),
                                const SizedBox(height: 6),
                                Text(translate(mode.$3),
                                    overflow: TextOverflow.ellipsis,
                                    maxLines: 1,
                                    style: const TextStyle(fontSize: 12)),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  BoxDecoration _goldDecoration(double radius) => BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFFFE3A0), Color(0xFFEDB348), Color(0xFFA76613)],
          stops: [0, 0.42, 1],
        ),
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: const Color(0xFFFFCE72)),
        boxShadow: const [
          BoxShadow(color: Color(0x65EBA343), blurRadius: 15, spreadRadius: 1),
        ],
      );

  Widget _dashboardCard(Widget child) => DecoratedBox(
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF251C13), Color(0xFF15100C)],
          ),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: const Color(0xFF634A2D)),
        ),
        child: child,
      );

  /// Callback for the connect button.
  /// Connects to the selected peer.
  void onConnect(
      {bool isFileTransfer = false,
      bool isViewCamera = false,
      bool isTerminal = false,
      bool isTcpTunneling = false}) {
    var id = _idController.id;
    connect(context, id,
        isFileTransfer: isFileTransfer,
        isViewCamera: isViewCamera,
        isTerminal: isTerminal,
        isTcpTunneling: isTcpTunneling);
  }

  MenuEntrySubMenu<String> _requestApprovalMenu(BuildContext context) {
    MenuEntryButton<String> action(String title,
            {bool isFileTransfer = false,
            bool isViewCamera = false,
            bool isTerminal = false,
            bool isTcpTunneling = false}) =>
        MenuEntryButton<String>(
          childBuilder: (style) => Text(translate(title), style: style),
          proc: () => connect(context, _idController.id,
              loginMethod: 'request-approval',
              isFileTransfer: isFileTransfer,
              isViewCamera: isViewCamera,
              isTerminal: isTerminal,
              isTcpTunneling: isTcpTunneling),
          padding: EdgeInsets.symmetric(horizontal: kDesktopMenuPadding.left),
          dismissOnClicked: true,
        );

    return MenuEntrySubMenu<String>(
      text: translate('Request approval'),
      dismissParentOnCanceled: true,
      padding: EdgeInsets.symmetric(horizontal: kDesktopMenuPadding.left),
      arrowScale: MenuConfig.iconScale,
      entries: [
        action('Connect'),
        action('Transfer file', isFileTransfer: true),
        if (!isViewCameraMenuHidden())
          action('View camera', isViewCamera: true),
        if (!isTerminalMenuHidden())
          action('${translate('Terminal')} (beta)', isTerminal: true),
        if (isDesktop && !isTcpTunnelingMenuHidden())
          action('TCP tunneling', isTcpTunneling: true),
      ],
    );
  }

  /// UI for the remote ID TextField.
  /// Search for a peer.
  Widget _buildRemoteIDTextField(BuildContext context) {
    var w = Container(
      width: widget.devicePanel == null ? 320 + 20 * 2 : double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 22),
      decoration: BoxDecoration(
          borderRadius: const BorderRadius.all(Radius.circular(13)),
          color: widget.devicePanel == null ? null : const Color(0xFF19130E),
          border: Border.all(
              color: widget.devicePanel == null
                  ? Theme.of(context).colorScheme.background
                  : const Color(0xFF634A2D))),
      child: Ink(
        child: Column(
          children: [
            if (widget.devicePanel != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 18),
                child: Row(
                  children: [
                    const Icon(Icons.link, size: 30, color: MyTheme.accent),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(translate('Remote connection'),
                              style: Theme.of(context)
                                  .textTheme
                                  .titleLarge
                                  ?.copyWith(fontWeight: FontWeight.w800)),
                          const SizedBox(height: 5),
                          Text(translate('Enter Remote ID'),
                              style: Theme.of(context).textTheme.bodyMedium),
                        ],
                      ),
                    ),
                  ],
                ),
              )
            else
              getConnectionPageTitle(context, false).marginOnly(bottom: 15),
            Row(
              children: [
                Expanded(
                    child: RawAutocomplete<Peer>(
                  optionsBuilder: (TextEditingValue textEditingValue) {
                    if (textEditingValue.text == '') {
                      _autocompleteOpts = const Iterable<Peer>.empty();
                    } else if (_allPeersLoader.peers.isEmpty &&
                        !_allPeersLoader.isPeersLoaded) {
                      Peer emptyPeer = Peer(
                        id: '',
                        username: '',
                        hostname: '',
                        alias: '',
                        platform: '',
                        tags: [],
                        hash: '',
                        password: '',
                        forceAlwaysRelay: false,
                        rdpPort: '',
                        rdpUsername: '',
                        loginName: '',
                        device_group_name: '',
                        note: '',
                      );
                      _autocompleteOpts = [emptyPeer];
                    } else {
                      String textWithoutSpaces =
                          textEditingValue.text.replaceAll(" ", "");
                      if (int.tryParse(textWithoutSpaces) != null) {
                        textEditingValue = TextEditingValue(
                          text: textWithoutSpaces,
                          selection: textEditingValue.selection,
                        );
                      }
                      String textToFind = textEditingValue.text.toLowerCase();
                      _autocompleteOpts = _allPeersLoader.peers
                          .where((peer) =>
                              peer.id.toLowerCase().contains(textToFind) ||
                              peer.username
                                  .toLowerCase()
                                  .contains(textToFind) ||
                              peer.hostname
                                  .toLowerCase()
                                  .contains(textToFind) ||
                              peer.alias.toLowerCase().contains(textToFind))
                          .toList();
                      _allPeersLoader.queryOnlines(_autocompleteOpts);
                    }
                    return _autocompleteOpts;
                  },
                  focusNode: _idFocusNode,
                  textEditingController: _idEditingController,
                  fieldViewBuilder: (
                    BuildContext context,
                    TextEditingController fieldTextEditingController,
                    FocusNode fieldFocusNode,
                    VoidCallback onFieldSubmitted,
                  ) {
                    updateTextAndPreserveSelection(
                        fieldTextEditingController, _idController.text);
                    return Obx(() => TextField(
                          autocorrect: false,
                          enableSuggestions: false,
                          keyboardType: TextInputType.visiblePassword,
                          focusNode: fieldFocusNode,
                          style: const TextStyle(
                            fontFamily: 'WorkSans',
                            fontSize: 22,
                            height: 1.4,
                          ),
                          maxLines: 1,
                          cursorColor:
                              Theme.of(context).textTheme.titleLarge?.color,
                          decoration: InputDecoration(
                              filled: false,
                              counterText: '',
                              prefixIcon: widget.devicePanel == null
                                  ? null
                                  : const Icon(Icons.person_outline,
                                      color: MyTheme.accent),
                              hintText: _idInputFocused.value
                                  ? null
                                  : translate('Enter Remote ID'),
                              contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 15, vertical: 13)),
                          controller: fieldTextEditingController,
                          inputFormatters: [IDTextInputFormatter()],
                          onChanged: (v) {
                            _idController.id = v;
                          },
                          onSubmitted: (_) {
                            if (widget.devicePanel == null) {
                              onConnect();
                            } else {
                              _connectDashboardMode();
                            }
                          },
                        ).workaroundFreezeLinuxMint());
                  },
                  onSelected: (option) {
                    setState(() {
                      _idController.id = option.id;
                      FocusScope.of(context).unfocus();
                    });
                  },
                  optionsViewBuilder: (BuildContext context,
                      AutocompleteOnSelected<Peer> onSelected,
                      Iterable<Peer> options) {
                    options = _autocompleteOpts;
                    double maxHeight = options.length * 50;
                    if (options.length == 1) {
                      maxHeight = 52;
                    } else if (options.length == 3) {
                      maxHeight = 146;
                    } else if (options.length == 4) {
                      maxHeight = 193;
                    }
                    maxHeight = maxHeight.clamp(0, 200);

                    return Align(
                      alignment: Alignment.topLeft,
                      child: Container(
                          decoration: BoxDecoration(
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withOpacity(0.3),
                                blurRadius: 5,
                                spreadRadius: 1,
                              ),
                            ],
                          ),
                          child: ClipRRect(
                              borderRadius: BorderRadius.circular(5),
                              child: Material(
                                elevation: 4,
                                child: ConstrainedBox(
                                  constraints: BoxConstraints(
                                    maxHeight: maxHeight,
                                    maxWidth: 319,
                                  ),
                                  child: _allPeersLoader.peers.isEmpty &&
                                          !_allPeersLoader.isPeersLoaded
                                      ? Container(
                                          height: 80,
                                          child: Center(
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                            ),
                                          ))
                                      : Padding(
                                          padding:
                                              const EdgeInsets.only(top: 5),
                                          child: ListView(
                                            children: options
                                                .map((peer) =>
                                                    AutocompletePeerTile(
                                                        onSelect: () =>
                                                            onSelected(peer),
                                                        peer: peer))
                                                .toList(),
                                          ),
                                        ),
                                ),
                              ))),
                    );
                  },
                )),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(top: 13.0),
              child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                if (widget.devicePanel != null)
                  Expanded(
                    child: DecoratedBox(
                      decoration: _goldDecoration(15),
                      child: ElevatedButton.icon(
                        onPressed: _connectDashboardMode,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.transparent,
                          foregroundColor: const Color(0xFF211508),
                          shadowColor: Colors.transparent,
                          minimumSize: const Size(0, 52),
                          textStyle: const TextStyle(
                              fontSize: 17, fontWeight: FontWeight.w800),
                        ),
                        icon: const Icon(Icons.swap_horiz),
                        label: Text(translate('Connect')),
                      ),
                    ),
                  )
                else
                  SizedBox(
                    height: 28.0,
                    child: ElevatedButton(
                      onPressed: () {
                        onConnect();
                      },
                      child: Text(translate("Connect")),
                    ),
                  ),
                if (widget.devicePanel != null &&
                    gFFI.peerTabModel.visibleEnabledOrderedIndexs.contains(1))
                  IconButton(
                    onPressed: _saveContact,
                    tooltip: translate('Add to Favorites'),
                    icon: const Icon(Icons.star_border, color: MyTheme.accent),
                  ),
                const SizedBox(width: 8),
                Container(
                  height: 28.0,
                  width: 28.0,
                  decoration: BoxDecoration(
                    border: Border.all(color: Theme.of(context).dividerColor),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Center(
                    child: StatefulBuilder(
                      builder: (context, setState) {
                        var offset = Offset(0, 0);
                        return Obx(() => InkWell(
                              child: _menuOpen.value
                                  ? Transform.rotate(
                                      angle: pi,
                                      child: Icon(IconFont.more, size: 14),
                                    )
                                  : Icon(IconFont.more, size: 14),
                              onTapDown: (e) {
                                offset = e.globalPosition;
                              },
                              onTap: () async {
                                _menuOpen.value = true;
                                final x = offset.dx;
                                final y = offset.dy;
                                await mod_menu
                                    .showMenu(
                                  context: context,
                                  position: RelativeRect.fromLTRB(x, y, x, y),
                                  items: [
                                    (
                                      'Transfer file',
                                      () => onConnect(isFileTransfer: true)
                                    ),
                                    if (!isViewCameraMenuHidden())
                                      (
                                        'View camera',
                                        () => onConnect(isViewCamera: true)
                                      ),
                                    if (!isTerminalMenuHidden())
                                      (
                                        '${translate('Terminal')} (beta)',
                                        () => onConnect(isTerminal: true)
                                      ),
                                    // `connect` routes this through the
                                    // desktop path only; the peer card gates
                                    // it the same way.
                                    if (isDesktop &&
                                        !isTcpTunnelingMenuHidden())
                                      (
                                        'TCP tunneling',
                                        () => onConnect(isTcpTunneling: true)
                                      ),
                                  ]
                                      .map<MenuEntryBase<String>>((e) =>
                                          MenuEntryButton<String>(
                                            childBuilder: (TextStyle? style) =>
                                                Text(
                                              translate(e.$1),
                                              style: style,
                                            ),
                                            proc: () => e.$2(),
                                            padding: EdgeInsets.symmetric(
                                                horizontal:
                                                    kDesktopMenuPadding.left),
                                            dismissOnClicked: true,
                                          ))
                                      .followedBy([
                                        MenuEntryDivider<String>(),
                                        _requestApprovalMenu(context),
                                      ])
                                      .map((e) => e.build(
                                          context,
                                          const MenuConfig(
                                              commonColor: CustomPopupMenuTheme
                                                  .commonColor,
                                              height:
                                                  CustomPopupMenuTheme.height,
                                              dividerHeight:
                                                  CustomPopupMenuTheme
                                                      .dividerHeight)))
                                      .expand((i) => i)
                                      .toList(),
                                  elevation: 8,
                                )
                                    .then((_) {
                                  _menuOpen.value = false;
                                });
                              },
                            ));
                      },
                    ),
                  ),
                ),
              ]),
            ),
            if (widget.devicePanel != null) ...[
              const SizedBox(height: 12),
              _connectionModes(),
            ],
          ],
        ),
      ),
    );
    return widget.devicePanel != null
        ? w
        : Container(constraints: const BoxConstraints(maxWidth: 600), child: w);
  }
}

class _DashboardRibbons extends CustomPainter {
  const _DashboardRibbons();

  @override
  void paint(Canvas canvas, Size size) {
    final area =
        Offset(0, size.height * 0.68) & Size(size.width, size.height * 0.32);
    for (final offset in [0.0, 0.095]) {
      final curve = Path()
        ..moveTo(0, size.height * (0.74 + offset))
        ..cubicTo(
          size.width * 0.34,
          size.height * (0.76 + offset),
          size.width * 0.45,
          size.height * (0.94 + offset),
          size.width,
          size.height * (0.89 + offset),
        );
      canvas.drawPath(
        curve,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 18
          ..color = const Color(0x44F2A129)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 11),
      );
      canvas.drawPath(
        curve,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..shader = const LinearGradient(
            colors: [Color(0xFFF6C36C), Color(0xFFFFE4A7), Color(0xFF855516)],
          ).createShader(area),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _DashboardRibbons oldDelegate) => false;
}
