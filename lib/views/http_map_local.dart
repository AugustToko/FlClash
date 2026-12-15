import 'dart:convert';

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

class HttpMapLocalView extends ConsumerStatefulWidget {
  const HttpMapLocalView({super.key});

  @override
  ConsumerState<HttpMapLocalView> createState() => _HttpMapLocalViewState();
}

class _HttpMapLocalViewState extends ConsumerState<HttpMapLocalView>
    with ArrivalCacheExtentMixin<HttpMapLocalView> {
  List<HttpMapLocalRule> get _rules =>
      ref.read(networkSettingProvider).httpMapLocalRules;

  void _replace(
    List<HttpMapLocalRule> original,
    List<HttpMapLocalRule> next, {
    bool repairing = false,
  }) {
    final current = ref.read(networkSettingProvider);
    if (!listEquals(original, current.httpMapLocalRules)) {
      dialogs.showBanner(
        context.appLocalizations.httpMapLocalChanged,
        level: BannerLevel.error,
      );
      return;
    }
    if (current.httpMapLocalEnabled || !repairing) {
      final issue = validateHttpMapLocalRules(next);
      if (issue != null) {
        dialogs.showBanner(issue.label, level: BannerLevel.error);
        return;
      }
    }
    ref
        .read(networkSettingProvider.notifier)
        .update((state) => state.copyWith(httpMapLocalRules: next));
  }

  Future<void> _edit(List<HttpMapLocalRule> original, [int? index]) async {
    final others = [...original];
    final rule = index == null ? null : others.removeAt(index);
    final repairing =
        rule != null &&
        !ref.read(networkSettingProvider).httpMapLocalEnabled &&
        validateHttpMapLocalRules(original) != null;
    final result = await showFormSheet<HttpMapLocalRule>(
      context: context,
      builder: (_) => _HttpMapLocalForm(
        rule: rule,
        otherRules: others,
        repairing: repairing,
      ),
    );
    if (!mounted || result == null) return;
    final next = [...original];
    if (index == null) {
      next.add(result);
    } else {
      next[index] = result;
    }
    _replace(original, next, repairing: repairing);
  }

  Future<void> _delete(List<HttpMapLocalRule> original, int index) async {
    final l = context.appLocalizations;
    final confirmed = await dialogs.showMessage(
      context: context,
      title: l.httpMapLocal,
      message: TextSpan(text: l.deleteTip(l.rule)),
      confirmText: l.delete,
      destructive: true,
    );
    if (!mounted || confirmed != true) return;
    _replace(original, [...original]..removeAt(index), repairing: true);
  }

  Widget _header(HttpMapLocalIssue? issue) {
    final l = context.appLocalizations;
    return Column(
      children: [
        ErrorBanner(message: issue?.label),
        generateSection(
          footer: l.httpMapLocalScope,
          items: [
            ConfigToggleItem(
              selector: networkSettingProvider.select(
                (state) => state.httpMapLocalEnabled,
              ),
              title: (l) => l.enabled,
              subtitle: (l) => l.httpMapLocalDescription,
              onChanged: (ref, enabled) {
                final issue = enabled
                    ? validateHttpMapLocalRules(_rules)
                    : null;
                if (issue != null) {
                  dialogs.showBanner(issue.label, level: BannerLevel.error);
                  return;
                }
                ref
                    .read(networkSettingProvider.notifier)
                    .update(
                      (state) => state.copyWith(httpMapLocalEnabled: enabled),
                    );
              },
            ),
          ],
        ),
        ListHeader(title: l.rules),
      ],
    );
  }

  Widget _item(List<HttpMapLocalRule> rules, int index) {
    final l = context.appLocalizations;
    final rule = rules[index];
    return ContextMenuRegion(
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
      child: ListItem(
        title: Text(rule.url, maxLines: 2, overflow: TextOverflow.ellipsis),
        subtitle: Text(
          rule.contentType,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: Text('${rule.status}'),
        onTap: () => _edit(rules, index),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    final rules = ref.watch(
      networkSettingProvider.select((state) => state.httpMapLocalRules),
    );
    final issue = validateHttpMapLocalRules(rules);
    final count = rules.isEmpty ? 1 : rules.length;
    return Scaffold(
      title: l.httpMapLocal,
      iconActions: [
        IconButtonData(
          glyph: AppGlyphs.addCircle,
          tooltip: l.add,
          onPressed: rules.length < maxHttpMapLocalRules
              ? () => _edit(rules)
              : null,
        ),
      ],
      body: Builder(
        builder: (context) => PrismListView(
          scrollCacheExtent: arrivalCacheExtent,
          padding: context.listInsets.page(
            top: context.sectionsTopPadding,
            bottom: 20 + context.bottomInset,
          ),
          itemCount: count + 2,
          itemBuilder: (_, index) {
            if (index == 0) return _header(issue);
            if (index > count) {
              return ListFooter(text: l.httpMapLocalLimits, last: true);
            }
            return ItemPositionProvider(
              position: ItemPosition.get(index - 1, count),
              child: rules.isEmpty
                  ? ListItem(title: Text(l.nullTip(l.rules)))
                  : _item(rules, index - 1),
            );
          },
        ),
      ),
    );
  }
}

class _HttpMapLocalForm extends StatefulWidget {
  final HttpMapLocalRule? rule;
  final List<HttpMapLocalRule> otherRules;

  final bool repairing;

  const _HttpMapLocalForm({
    required this.rule,
    required this.otherRules,
    required this.repairing,
  });

  @override
  State<_HttpMapLocalForm> createState() => _HttpMapLocalFormState();
}

class _HttpMapLocalFormState extends State<_HttpMapLocalForm> {
  late final TextEditingController _url;
  late final TextEditingController _status;
  late final TextEditingController _contentType;
  late final TextEditingController _body;
  final _bodySectionKey = GlobalKey();
  bool _attempted = false;

  @override
  void initState() {
    super.initState();
    _url = TextEditingController(text: widget.rule?.url);
    _status = TextEditingController(text: '${widget.rule?.status ?? 200}');
    _contentType = TextEditingController(
      text: widget.rule?.contentType ?? 'text/plain; charset=utf-8',
    );
    _body = TextEditingController(text: widget.rule?.body);
  }

  @override
  void dispose() {
    _url.dispose();
    _status.dispose();
    _contentType.dispose();
    _body.dispose();
    super.dispose();
  }

  HttpMapLocalRule get _rule => HttpMapLocalRule(
    url: _url.text.trim(),
    status: _status.text.length == 3
        ? int.tryParse(_status.text, radix: 10) ?? 0
        : 0,
    contentType: _contentType.text.trim(),
    body: _body.text,
  );

  late final _otherKeys = {
    for (final rule in widget.otherRules) httpMapLocalUrlKey(rule.url),
  };
  late final _otherBytes = widget.otherRules.fold<int>(
    0,
    (bytes, rule) => bytes + utf8.encode(rule.body).length,
  );

  HttpMapLocalIssue? _validate(HttpMapLocalRule candidate) {
    if (!widget.repairing) {
      return validateHttpMapLocalRules([...widget.otherRules, candidate]);
    }
    // A disabled backup can have several broken rows. Repair one at a time
    // without introducing a collision or increasing an oversized total.
    final issue = validateHttpMapLocalRules([candidate]);
    if (issue != null) return issue;
    if (_otherKeys.contains(httpMapLocalUrlKey(candidate.url))) {
      return HttpMapLocalIssue.duplicateUrl;
    }
    final bytes = utf8.encode(candidate.body).length;
    if (_otherBytes + bytes > maxHttpMapLocalTotalBytes &&
        bytes > utf8.encode(widget.rule!.body).length) {
      return HttpMapLocalIssue.totalTooLarge;
    }
    return null;
  }

  void _changed(String _) {
    if (_attempted) setState(() {});
  }

  void _save() {
    final rule = _rule;
    if (_validate(rule) != null) {
      setState(() => _attempted = true);
      FocusScope.of(context).unfocus();
      final bodyContext = _bodySectionKey.currentContext;
      if (bodyContext != null) {
        final position = Scrollable.maybeOf(bodyContext)?.position;
        position?.jumpTo(position.minScrollExtent);
      }
      return;
    }
    Navigator.of(context).pop(rule);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    final issue = _attempted ? _validate(_rule) : null;
    return FormPage(
      title: widget.rule == null ? l.add : l.edit,
      onSave: _save,
      error: issue?.label,
      children: [
        generateSection(
          items: [
            FormRow(
              title: l.url,
              invalid:
                  issue == HttpMapLocalIssue.invalidUrl ||
                  issue == HttpMapLocalIssue.duplicateUrl,
              trailing: FormRowTextField(
                key: const ValueKey('http-map-local-url'),
                controller: _url,
                autofocus: widget.rule == null,
                autocorrect: false,
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.next,
                hintText: 'http://example.test/api',
                onChanged: _changed,
              ),
            ),
            FormRow(
              title: l.statusCode,
              invalid: issue == HttpMapLocalIssue.invalidStatus,
              trailing: FormRowTextField(
                key: const ValueKey('http-map-local-status'),
                controller: _status,
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.next,
                onChanged: _changed,
              ),
            ),
            FormRow(
              title: l.httpMapLocalContentType,
              invalid: issue == HttpMapLocalIssue.invalidContentType,
              trailing: FormRowTextField(
                key: const ValueKey('http-map-local-content-type'),
                controller: _contentType,
                autocorrect: false,
                textInputAction: TextInputAction.next,
                onChanged: _changed,
              ),
            ),
          ],
        ),
        generateSection(
          title: l.responseBody,
          items: [
            Padding(
              key: _bodySectionKey,
              padding: const EdgeInsets.all(16),
              child: TextField(
                key: const ValueKey('http-map-local-body'),
                controller: _body,
                autocorrect: false,
                minLines: 3,
                maxLines: 12,
                keyboardType: TextInputType.multiline,
                onChanged: _changed,
              ),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Text(l.httpMapLocalLimits),
        ),
      ],
    );
  }
}
