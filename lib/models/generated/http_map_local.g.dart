// GENERATED CODE - DO NOT MODIFY BY HAND

part of '../http_map_local.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

_HttpMapLocalRule _$HttpMapLocalRuleFromJson(Map<String, dynamic> json) =>
    _HttpMapLocalRule(
      url: json['url'] as String,
      status: (json['status'] as num?)?.toInt() ?? 200,
      contentType:
          json['contentType'] as String? ?? 'text/plain; charset=utf-8',
      body: json['body'] as String? ?? '',
    );

Map<String, dynamic> _$HttpMapLocalRuleToJson(_HttpMapLocalRule instance) =>
    <String, dynamic>{
      'url': instance.url,
      'status': instance.status,
      'contentType': instance.contentType,
      'body': instance.body,
    };
