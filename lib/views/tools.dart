import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/about.dart';
import 'package:fl_clash/views/access.dart';
import 'package:fl_clash/views/backup_and_restore.dart';
import 'package:fl_clash/views/config/general.dart';
import 'package:fl_clash/views/hotkey.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'config/advanced.dart';
import 'developer.dart';
import 'disclaimer.dart';
import 'dns_diagnostics.dart';
import 'http_transactions.dart';
import 'http_map_local.dart';
import 'http_url_rewrite.dart';
import 'network_logbook.dart';
import 'rule_preview.dart';
import 'theme.dart';
import 'tls_inspection.dart';

class ToolsView extends ConsumerStatefulWidget {
  const ToolsView({super.key});

  @override
  ConsumerState<ToolsView> createState() => _ToolViewState();
}

class _ToolViewState extends ConsumerState<ToolsView> {
  late final ScrollController _controller;

  @override
  void initState() {
    super.initState();
    _controller = sheetScrollController(context);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Widget _buildNavigationMenuItem(NavigationItem navigationItem) {
    return ListItem.open(
      leading: GlyphIcon(navigationItem.glyph),
      title: Text(navigationItem.label.label),
      widget: navigationItem.builder(context),
      forceFull: navigationItem.modes.contains(NavigationItemMode.moreFull),
    );
  }

  Widget _getOtherList(bool enableDeveloperMode) {
    return generateSection(
      title: context.appLocalizations.other,
      items: [
        const _DisclaimerItem(),
        if (enableDeveloperMode) const _DeveloperItem(),
        const _InfoItem(),
      ],
    );
  }

  Widget _getDiagnosticsList() {
    return generateSection(
      title: context.appLocalizations.diagnostics,
      items: const [
        _NetworkLogbookItem(),
        _RulePreviewItem(),
        _DnsDiagnosticsItem(),
        _HttpTransactionsItem(),
        _HttpUrlRewriteItem(),
        _HttpMapLocalItem(),
        _TlsInspectionItem(),
      ],
    );
  }

  Widget _getSettingList() {
    return generateSection(
      title: context.appLocalizations.settings,
      items: [
        const _LocaleItem(),
        const _ThemeItem(),
        if (system.isDesktop) const _HotkeyItem(),
        if (system.isAndroid) const _AccessItem(),
        const _BackupItem(),
        const _AdvancedConfigItem(),
        const _GeneralItem(),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final developerMode = ref.watch(
      appSettingProvider.select((state) => state.developerMode),
    );
    final items = [
      Consumer(
        builder: (_, ref, _) {
          final state = ref.watch(moreToolsSelectorStateProvider);
          if (state.navigationItems.isEmpty) {
            return Container();
          }
          return generateSection(
            items: state.navigationItems.map(_buildNavigationMenuItem),
          );
        },
      ),
      _getDiagnosticsList(),
      _getSettingList(),
      _getOtherList(developerMode),
    ];
    return Scaffold(
      title: context.appLocalizations.tools,
      body: Builder(
        builder: (context) => PrismListView(
          key: toolsStoreKey,
          controller: _controller,
          itemCount: items.length,
          itemBuilder: (_, index) => items[index],
          padding: context.listInsets.page(
            top: context.sectionsTopPadding,
            bottom: 20 + context.bottomInset,
          ),
        ),
      ),
    );
  }
}

class _NetworkLogbookItem extends StatelessWidget {
  const _NetworkLogbookItem();

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    return ListItem.open(
      leading: const GlyphIcon(AppGlyphs.clock),
      title: Text(l.timeline),
      subtitle: Text(l.networkLogbookDescription),
      builder: (_) => const NetworkLogbookView(),
    );
  }
}

class _RulePreviewItem extends StatelessWidget {
  const _RulePreviewItem();

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    return ListItem.open(
      leading: const GlyphIcon(AppGlyphs.rules),
      title: Text(l.rulePreview),
      subtitle: Text(l.rulePreviewDesc),
      builder: (_) => const RulePreviewView(),
    );
  }
}

class _DnsDiagnosticsItem extends StatelessWidget {
  const _DnsDiagnosticsItem();

  @override
  Widget build(BuildContext context) {
    return ListItem.open(
      leading: const GlyphIcon(AppGlyphs.dns),
      title: Text(context.appLocalizations.dnsDiagnostics),
      subtitle: Text(context.appLocalizations.dnsDiagnosticsDesc),
      builder: (_) => const DnsDiagnosticsView(),
    );
  }
}

class _HttpTransactionsItem extends StatelessWidget {
  const _HttpTransactionsItem();

  @override
  Widget build(BuildContext context) {
    return ListItem.open(
      leading: const GlyphIcon(AppGlyphs.requests),
      title: Text(context.appLocalizations.httpTransactionInspector),
      subtitle: Text(context.appLocalizations.httpTransactionInspectorDesc),
      builder: (_) => const HttpTransactionsView(),
    );
  }
}

class _HttpUrlRewriteItem extends StatelessWidget {
  const _HttpUrlRewriteItem();

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    return ListItem.open(
      leading: const GlyphIcon(AppGlyphs.link),
      title: Text(l.httpUrlRewrite),
      subtitle: Text(l.httpUrlRewriteDescription),
      builder: (_) => const HttpUrlRewriteView(),
    );
  }
}

class _HttpMapLocalItem extends StatelessWidget {
  const _HttpMapLocalItem();

  @override
  Widget build(BuildContext context) {
    return ListItem.open(
      leading: const GlyphIcon(AppGlyphs.swap),
      title: Text(context.appLocalizations.httpMapLocal),
      subtitle: Text(context.appLocalizations.httpMapLocalDescription),
      builder: (_) => const HttpMapLocalView(),
    );
  }
}

class _TlsInspectionItem extends StatelessWidget {
  const _TlsInspectionItem();

  @override
  Widget build(BuildContext context) {
    return ListItem.open(
      leading: const GlyphIcon(AppGlyphs.lock),
      title: Text(context.appLocalizations.tlsInspectionFoundation),
      subtitle: Text(context.appLocalizations.tlsInspectionFoundationDesc),
      builder: (_) => const TlsInspectionView(),
    );
  }
}

class _LocaleItem extends ConsumerWidget {
  const _LocaleItem();

  String _getLocaleString(BuildContext context, Locale? locale) {
    if (locale == null) return context.appLocalizations.defaultText;
    return locale.label;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final locale = ref.watch(
      appSettingProvider.select((state) => state.locale),
    );
    final currentLocale = getLocaleForString(locale);
    return ListItem<Locale?>.options(
      leading: const GlyphIcon(AppGlyphs.language),
      title: Text(context.appLocalizations.language),
      options: [null, ...AppLocalizations.supportedLocales],
      onChanged: (Locale? locale) {
        ref
            .read(appSettingProvider.notifier)
            .update((state) => state.copyWith(locale: locale?.toString()));
      },
      textBuilder: (locale) => _getLocaleString(context, locale),
      value: currentLocale == null
          ? null
          : basicLocaleListResolution([
              currentLocale,
            ], AppLocalizations.supportedLocales),
    );
  }
}

class _ThemeItem extends StatelessWidget {
  const _ThemeItem();

  @override
  Widget build(BuildContext context) {
    return ListItem.open(
      leading: const GlyphIcon(AppGlyphs.paintbrush),
      title: Text(context.appLocalizations.theme),
      widget: const ThemeView(),
    );
  }
}

class _BackupItem extends StatelessWidget {
  const _BackupItem();

  @override
  Widget build(BuildContext context) {
    return ListItem.open(
      leading: const GlyphIcon(AppGlyphs.cloudSync),
      title: Text(context.appLocalizations.backupAndRestore),
      widget: const BackupAndRestore(),
    );
  }
}

class _HotkeyItem extends StatelessWidget {
  const _HotkeyItem();

  @override
  Widget build(BuildContext context) {
    return ListItem.open(
      leading: const GlyphIcon(AppGlyphs.keyboard),
      title: Text(context.appLocalizations.hotkeyManagement),
      widget: const HotKeyView(),
    );
  }
}

class _AccessItem extends StatelessWidget {
  const _AccessItem();

  @override
  Widget build(BuildContext context) {
    return ListItem.open(
      leading: const GlyphIcon(AppGlyphs.appsList),
      title: Text(context.appLocalizations.accessControl),
      widget: const AccessView(),
    );
  }
}

class _GeneralItem extends StatelessWidget {
  const _GeneralItem();

  @override
  Widget build(BuildContext context) {
    return ListItem.open(
      leading: const GlyphIcon(AppGlyphs.settings),
      title: Text(context.appLocalizations.general),
      widget: const GeneralView(),
    );
  }
}

class _AdvancedConfigItem extends StatelessWidget {
  const _AdvancedConfigItem();

  @override
  Widget build(BuildContext context) {
    return ListItem.open(
      leading: const GlyphIcon(AppGlyphs.wrench),
      title: Text(context.appLocalizations.advancedConfig),
      widget: const AdvancedConfigView(),
    );
  }
}

class _DisclaimerItem extends StatelessWidget {
  const _DisclaimerItem();

  @override
  Widget build(BuildContext context) {
    return ListItem.open(
      leading: const GlyphIcon(AppGlyphs.gavel),
      title: Text(context.appLocalizations.disclaimer),
      widget: const DisclaimerView(),
    );
  }
}

class _InfoItem extends StatelessWidget {
  const _InfoItem();

  @override
  Widget build(BuildContext context) {
    return ListItem.open(
      leading: const GlyphIcon(AppGlyphs.info),
      title: Text(context.appLocalizations.about),
      widget: const AboutView(),
    );
  }
}

class _DeveloperItem extends StatelessWidget {
  const _DeveloperItem();

  @override
  Widget build(BuildContext context) {
    return ListItem.open(
      leading: const GlyphIcon(AppGlyphs.cpu),
      title: Text(context.appLocalizations.developerMode),
      widget: const DeveloperView(),
    );
  }
}
