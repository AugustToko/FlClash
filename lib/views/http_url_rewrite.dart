import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class HttpUrlRewriteView extends ConsumerStatefulWidget {
  const HttpUrlRewriteView({super.key});

  @override
  ConsumerState<HttpUrlRewriteView> createState() => _HttpUrlRewriteViewState();
}

class _HttpUrlRewriteViewState extends ConsumerState<HttpUrlRewriteView>
    with ArrivalCacheExtentMixin<HttpUrlRewriteView> {
  void _replace(
    List<HttpUrlRewriteRule> original,
    List<HttpUrlRewriteRule> next,
  ) {
    final state = ref.read(networkSettingProvider);
    if (!listEquals(original, state.httpUrlRewriteRules)) {
      dialogs.showBanner(
        context.appLocalizations.httpMapLocalChanged,
        level: BannerLevel.error,
      );
      return;
    }
    if (state.httpUrlRewriteEnabled) {
      final issue = validateHttpUrlRewriteRules(next);
      if (issue != null) {
        dialogs.showBanner(issue.label, level: BannerLevel.error);
        return;
      }
    }
    ref
        .read(networkSettingProvider.notifier)
        .update((state) => state.copyWith(httpUrlRewriteRules: next));
  }

  Future<void> _edit(List<HttpUrlRewriteRule> original, [int? index]) async {
    final others = [...original];
    final rule = index == null ? null : others.removeAt(index);
    final result = await showFormSheet<HttpUrlRewriteRule>(
      context: context,
      builder: (_) => _HttpUrlRewriteForm(rule: rule, otherRules: others),
    );
    if (!mounted || result == null) return;
    final next = [...original];
    if (index == null) {
      next.add(result);
    } else {
      next[index] = result;
    }
    _replace(original, next);
  }

  Future<void> _delete(List<HttpUrlRewriteRule> original, int index) async {
    final l = context.appLocalizations;
    final confirmed = await dialogs.showMessage(
      context: context,
      title: l.httpUrlRewrite,
      message: TextSpan(text: l.deleteTip(l.rule)),
      confirmText: l.delete,
      destructive: true,
    );
    if (!mounted || confirmed != true) return;
    _replace(original, [...original]..removeAt(index));
  }

  Widget _header(HttpUrlRewriteIssue? issue, bool empty) {
    final l = context.appLocalizations;
    return Column(
      children: [
        ErrorBanner(message: issue?.label),
        generateSection(
          footer: l.httpUrlRewriteScope,
          items: [
            ConfigToggleItem(
              selector: networkSettingProvider.select(
                (state) => state.httpUrlRewriteEnabled,
              ),
              title: (l) => l.enabled,
              subtitle: (l) => l.httpUrlRewriteDescription,
              onChanged: (ref, enabled) {
                final issue = enabled
                    ? validateHttpUrlRewriteRules(
                        ref.read(networkSettingProvider).httpUrlRewriteRules,
                      )
                    : null;
                if (issue != null) {
                  dialogs.showBanner(issue.label, level: BannerLevel.error);
                  return;
                }
                ref
                    .read(networkSettingProvider.notifier)
                    .update(
                      (state) => state.copyWith(httpUrlRewriteEnabled: enabled),
                    );
              },
            ),
          ],
        ),
        ListHeader(title: l.rules),
        if (empty)
          ItemPositionProvider(
            position: ItemPosition.get(0, 1),
            child: ListItem(title: Text(l.nullTip(l.rules))),
          ),
      ],
    );
  }

  Widget _row(List<HttpUrlRewriteRule> rules, int index, bool valid) {
    final l = context.appLocalizations;
    final rule = rules[index];
    return SortableItem(
      key: valid ? ValueKey(rule.pattern) : ValueKey(index),
      index: index,
      child: ContextMenuRegion(
        menuItems: [
          PopupMenuItem(
            glyph: AppGlyphs.compose,
            label: l.edit,
            onPressed: () => _edit(rules, index),
          ),
          PopupMenuItem(
            glyph: AppGlyphs.delete,
            label: l.delete,
            danger: true,
            onPressed: () => _delete(rules, index),
          ),
        ],
        child: ItemPositionProvider(
          position: ItemPosition.get(index, rules.length),
          child: ListItem(
            title: Text(
              rule.pattern,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              rule.action == HttpUrlRewriteAction.reject
                  ? rule.action.label
                  : '${rule.action.label} · ${rule.destination}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            onTap: () => _edit(rules, index),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    final rules = ref.watch(
      networkSettingProvider.select((state) => state.httpUrlRewriteRules),
    );
    final issue = validateHttpUrlRewriteRules(rules);
    return Scaffold(
      title: l.httpUrlRewrite,
      canSort: issue == null && rules.length > 1,
      iconActions: [
        IconButtonData(
          glyph: AppGlyphs.addCircle,
          tooltip: l.add,
          onPressed: issue == null && rules.length < maxHttpUrlRewriteRules
              ? () => _edit(rules)
              : null,
        ),
      ],
      body: Builder(
        builder: (context) => PrismReorderableListView(
          scrollCacheExtent: arrivalCacheExtent,
          padding: context.listInsets.page(
            top: context.sectionsTopPadding,
            bottom: 20 + context.bottomInset,
          ),
          header: _header(issue, rules.isEmpty),
          footer: l.httpUrlRewriteLimits,
          itemCount: rules.length,
          itemBuilder: (_, index) => _row(rules, index, issue == null),
          proxyDecorator: (_, index, animation) => commonProxyDecorator(
            _row(rules, index, issue == null),
            index,
            animation,
          ),
          onReorderItem: (from, to) =>
              _replace(rules, rules.copyAndReorder(from, to)),
        ),
      ),
    );
  }
}

class _HttpUrlRewriteForm extends StatefulWidget {
  final HttpUrlRewriteRule? rule;
  final List<HttpUrlRewriteRule> otherRules;

  const _HttpUrlRewriteForm({required this.rule, required this.otherRules});

  @override
  State<_HttpUrlRewriteForm> createState() => _HttpUrlRewriteFormState();
}

class _HttpUrlRewriteFormState extends State<_HttpUrlRewriteForm> {
  late final _pattern = TextEditingController(text: widget.rule?.pattern);
  late final _destination = TextEditingController(
    text: widget.rule?.destination,
  );
  late final _otherPatterns = widget.otherRules
      .map((rule) => httpUrlRewritePatternKey(rule.pattern))
      .nonNulls
      .toSet();
  late HttpUrlRewriteAction _action =
      widget.rule?.action ?? HttpUrlRewriteAction.redirect302;
  bool _attempted = false;

  @override
  void dispose() {
    _pattern.dispose();
    _destination.dispose();
    super.dispose();
  }

  HttpUrlRewriteRule get _rule => HttpUrlRewriteRule(
    pattern: _pattern.text,
    action: _action,
    destination: _action == HttpUrlRewriteAction.reject
        ? ''
        : _destination.text,
  );

  void _changed(String _) {
    if (_attempted) setState(() {});
  }

  void _save() {
    final rule = _rule;
    if (validateHttpUrlRewriteRule(rule, _otherPatterns) != null) {
      setState(() => _attempted = true);
      FocusScope.of(context).unfocus();
      return;
    }
    Navigator.of(context).pop(rule);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    final issue = _attempted
        ? validateHttpUrlRewriteRule(_rule, _otherPatterns)
        : null;
    final redirect = _action != HttpUrlRewriteAction.reject;
    return FormPage(
      title: widget.rule == null ? l.add : l.edit,
      onSave: _save,
      error: issue?.label,
      children: [
        generateSection(
          footer: l.httpUrlRewriteHint,
          items: [
            FormRow(
              title: l.source,
              invalid:
                  issue == HttpUrlRewriteIssue.invalidPattern ||
                  issue == HttpUrlRewriteIssue.duplicatePattern,
              trailing: FormRowTextField(
                key: const ValueKey('http-url-rewrite-pattern'),
                controller: _pattern,
                autofocus: widget.rule == null,
                keyboardType: TextInputType.url,
                textInputAction: redirect
                    ? TextInputAction.next
                    : TextInputAction.done,
                autocorrect: false,
                hintText: 'http://example.test/api/*',
                onChanged: _changed,
              ),
            ),
            ListItem<HttpUrlRewriteAction>.options(
              title: Text(l.action),
              options: HttpUrlRewriteAction.values,
              value: _action,
              textBuilder: (action) => action.label,
              onChanged: (action) => setState(() => _action = action),
            ),
            if (redirect)
              FormRow(
                title: l.destination,
                invalid:
                    issue == HttpUrlRewriteIssue.invalidDestination ||
                    issue == HttpUrlRewriteIssue.redirectLoop,
                trailing: FormRowTextField(
                  key: const ValueKey('http-url-rewrite-destination'),
                  controller: _destination,
                  keyboardType: TextInputType.url,
                  autocorrect: false,
                  hintText: r'https://example.test/v2/$1',
                  onChanged: _changed,
                ),
              ),
          ],
        ),
      ],
    );
  }
}
