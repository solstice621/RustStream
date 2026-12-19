import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/pages/desktop_home_page.dart';
import 'package:flutter_hbb/desktop/pages/desktop_setting_page.dart';
import 'package:flutter_hbb/desktop/widgets/tabbar_widget.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/state_model.dart';
import 'package:get/get.dart';
import 'package:window_manager/window_manager.dart';
// import 'package:flutter/services.dart';

import '../../common/shared_state.dart';
import '../widgets/live_studio.dart';

class DesktopTabPage extends StatefulWidget {
  static final liveMode = false.obs;

  static StudioLayout get homeLayout => StudioLayout.select(
        windows: isWindows || (!isWeb && isMacOS),
        macOS: isMacOS,
        liveMode: liveMode.value,
        incomingOnly: bind.isIncomingOnly(),
        outgoingOnly: bind.isOutgoingOnly(),
      );

  const DesktopTabPage({Key? key}) : super(key: key);

  @override
  State<DesktopTabPage> createState() => _DesktopTabPageState();

  static void onAddSetting(
      {SettingsTabKey initialPage = SettingsTabKey.general}) {
    try {
      DesktopTabController tabController = Get.find<DesktopTabController>();
      tabController.add(TabInfo(
          key: kTabLabelSettingPage,
          label: kTabLabelSettingPage,
          selectedIcon: Icons.build_sharp,
          unselectedIcon: Icons.build_outlined,
          page: DesktopSettingPage(
            key: const ValueKey(kTabLabelSettingPage),
            initialTabkey: initialPage,
          )));
    } catch (e) {
      debugPrintStack(label: '$e');
    }
  }
}

class _DesktopTabPageState extends State<DesktopTabPage> {
  final tabController = DesktopTabController(tabType: DesktopTabType.main);
  final _tools = false.obs;

  _DesktopTabPageState() {
    DesktopTabPage.liveMode.value = !isWeb &&
        (isMacOS || isWindows) &&
        mainGetBoolOptionSync(kOptionLiveModeDefault);
    RemoteCountState.init();
    Get.put<DesktopTabController>(tabController);
    tabController.add(TabInfo(
        key: kTabLabelHomePage,
        label: kTabLabelHomePage,
        selectedIcon: Icons.home_sharp,
        unselectedIcon: Icons.home_outlined,
        closable: false,
        page: DesktopHomePage(
          tools: _tools,
          key: const ValueKey(kTabLabelHomePage),
        )));
    if (bind.isIncomingOnly()) {
      tabController.onSelected = (key) {
        if (key == kTabLabelHomePage) {
          windowManager.setSize(getIncomingOnlyHomeSize());
          setResizable(false);
        } else {
          windowManager.setSize(getIncomingOnlySettingsSize());
          setResizable(true);
        }
      };
    }
  }

  @override
  void initState() {
    super.initState();
    // HardwareKeyboard.instance.addHandler(_handleKeyEvent);
  }

  /*
  bool _handleKeyEvent(KeyEvent event) {
    if (!mouseIn && event is KeyDownEvent) {
      print('key down: ${event.logicalKey}');
      shouldBeBlocked(_block, canBeBlocked);
    }
    return false; // allow it to propagate
  }
  */

  @override
  void dispose() {
    // HardwareKeyboard.instance.removeHandler(_handleKeyEvent);
    Get.delete<DesktopTabController>();

    super.dispose();
  }

  Widget? _studioHeader() {
    final layout = DesktopTabPage.homeLayout;
    if (layout == StudioLayout.classic) return null;
    final state = tabController.state.value;
    if (state.tabs.any((tab) =>
        tab.key != kTabLabelHomePage && tab.key != kTabLabelSettingPage)) {
      return null;
    }
    final settings = state.selected == 1;
    return StudioHeader(
      translate: translate,
      tools: settings || _tools.value,
      toggleTools: !settings && (layout == StudioLayout.host || isWindows || isMacOS) ? null : () {
        if (settings) {
          _tools.value = false;
          tabController.remove(1);
        } else {
          _tools.toggle();
        }
      },
      settings: settings || bind.isDisableSettings()
          ? null
          : DesktopTabPage.onAddSetting,
    );
  }

  @override
  Widget build(BuildContext context) {
    final tabWidget = Scaffold(
      backgroundColor: Theme.of(context).colorScheme.background,
      body: Obx(() => DesktopTab(
            controller: tabController,
            homeHeader: _studioHeader(),
            tail: Offstage(
              offstage: bind.isIncomingOnly() || bind.isDisableSettings(),
              child: ActionIcon(
                message: 'Settings',
                icon: IconFont.menu,
                onTap: DesktopTabPage.onAddSetting,
                isClose: false,
              ),
            ),
          )),
    );
    return isMacOS || kUseCompatibleUiMode
        ? tabWidget
        : Obx(
            () => DragToResizeArea(
              resizeEdgeSize: stateGlobal.resizeEdgeSize.value,
              enableResizeEdges: windowManagerEnableResizeEdges,
              child: tabWidget,
            ),
          );
  }
}
