import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class HttpMapLocalView extends ConsumerStatefulWidget {
  const HttpMapLocalView({super.key});

  @override
  ConsumerState<HttpMapLocalView> createState() => _HttpMapLocalViewState();
}

class _HttpMapLocalViewState extends ConsumerState<HttpMapLocalView> {
  List<HttpMapLocalRule> get _rules =>
      ref.read(networkSettingProvider).httpMapLocalRules;

  void _save(List<HttpMapLocalRule> rules) {
    final issue = validateHttpMapLocalRules(rules);
    if (issue != null) {
      dialogs.showBanner(issue.label, level: BannerLevel.error);
      return;
    }
    ref
        .read(networkSettingProvider.notifier)
        .update((state) => state.copyWith(httpMapLocalRules: rules));
  }

  Future<void> _edit([HttpMapLocalRule? rule]) async {
    final result = await showFormSheet<HttpMapLocalRule>(
      context: context,
      builder: (_) => _HttpMapLocalForm(
        rule: rule,
        otherRules: _rules.where((item) => item != rule).toList(),
      ),
    );
    if (!mounted || result == null) return;
    final rules = _rules;
    if (rule == null) {
      _save([...rules, result]);
      return;
    }
    final index = rules.indexOf(rule);
    if (index < 0) {
      dialogs.showBanner(
        context.appLocalizations.httpMapLocalChanged,
        level: BannerLevel.error,
      );
      return;
    }
    _save([...rules]..[index] = result);
  }

  Future<void> _delete(HttpMapLocalRule rule) async {
    final l = context.appLocalizations;
    final confirmed = await dialogs.showMessage(
      context: context,
      title: l.httpMapLocal,
      message: TextSpan(text: l.deleteTip(l.rule)),
      confirmText: l.delete,
      destructive: true,
    );
    if (!mounted || confirmed != true) return;
    ref
        .read(networkSettingProvider.notifier)
        .update(
          (state) => state.copyWith(
            httpMapLocalRules: state.httpMapLocalRules
                .where((item) => item != rule)
                .toList(),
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
    return Scaffold(
      title: l.httpMapLocal,
      iconActions: [
        IconButtonData(
          glyph: AppGlyphs.addCircle,
          tooltip: l.add,
          onPressed: rules.length < maxHttpMapLocalRules ? _edit : null,
        ),
      ],
      body: Builder(
        builder: (context) => ListView(
          padding: context.listInsets.page(
            top: context.sectionsTopPadding,
            bottom: 20 + context.bottomInset,
          ),
          children: [
            ErrorBanner(message: issue?.label),
            generateSection(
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
                          (state) =>
                              state.copyWith(httpMapLocalEnabled: enabled),
                        );
                  },
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(l.httpMapLocalScope),
            ),
            generateSection(
              title: l.rules,
              items: [
                if (rules.isEmpty) ListItem(title: Text(l.nullTip(l.rules))),
                for (final rule in rules)
                  ContextMenuRegion(
                    menuItems: [
                      PopupMenuItem(
                        glyph: AppGlyphs.compose,
                        label: l.edit,
                        onPressed: () => _edit(rule),
                      ),
                      PopupMenuItem(
                        glyph: AppGlyphs.delete,
                        label: l.delete,
                        danger: true,
                        onPressed: () => _delete(rule),
                      ),
                    ],
                    child: ListItem(
                      title: Text(
                        rule.url,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text('${rule.status} · ${rule.contentType}'),
                      onTap: () => _edit(rule),
                    ),
                  ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(l.httpMapLocalLimits),
            ),
          ],
        ),
      ),
    );
  }
}

class _HttpMapLocalForm extends StatefulWidget {
  final HttpMapLocalRule? rule;
  final List<HttpMapLocalRule> otherRules;

  const _HttpMapLocalForm({required this.rule, required this.otherRules});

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

  void _changed(String _) {
    if (_attempted) setState(() {});
  }

  void _save() {
    final rule = _rule;
    if (validateHttpMapLocalRules([...widget.otherRules, rule]) != null) {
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
    final issue = _attempted
        ? validateHttpMapLocalRules([...widget.otherRules, _rule])
        : null;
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
