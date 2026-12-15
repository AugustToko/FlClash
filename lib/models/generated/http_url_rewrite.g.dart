// GENERATED CODE - DO NOT MODIFY BY HAND

part of '../http_url_rewrite.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

_HttpUrlRewriteRule _$HttpUrlRewriteRuleFromJson(Map<String, dynamic> json) =>
    _HttpUrlRewriteRule(
      pattern: json['pattern'] as String,
      action: $enumDecode(_$HttpUrlRewriteActionEnumMap, json['action']),
      destination: json['destination'] as String? ?? '',
    );

Map<String, dynamic> _$HttpUrlRewriteRuleToJson(_HttpUrlRewriteRule instance) =>
    <String, dynamic>{
      'pattern': instance.pattern,
      'action': _$HttpUrlRewriteActionEnumMap[instance.action]!,
      'destination': instance.destination,
    };

const _$HttpUrlRewriteActionEnumMap = {
  HttpUrlRewriteAction.redirect302: '302',
  HttpUrlRewriteAction.redirect307: '307',
  HttpUrlRewriteAction.reject: 'reject',
};
