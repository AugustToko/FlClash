// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint, type=warning, deprecated_member_use, deprecated_member_use_from_same_package
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of '../http_map_local.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
T _$identity<T>(T value) => value;

/// @nodoc
mixin _$HttpMapLocalRule {

 String get url; int get status; String get contentType; String get body;
/// Create a copy of HttpMapLocalRule
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$HttpMapLocalRuleCopyWith<HttpMapLocalRule> get copyWith => _$HttpMapLocalRuleCopyWithImpl<HttpMapLocalRule>(this as HttpMapLocalRule, _$identity);

  /// Serializes this HttpMapLocalRule to a JSON map.
  Map<String, dynamic> toJson();


@override
bool operator ==(Object other) {
  final _this = this as HttpMapLocalRule;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is HttpMapLocalRule&&(identical(other.url, _this.url) || other.url == _this.url)&&(identical(other.status, _this.status) || other.status == _this.status)&&(identical(other.contentType, _this.contentType) || other.contentType == _this.contentType)&&(identical(other.body, _this.body) || other.body == _this.body));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
  final _this = this as HttpMapLocalRule;
  return Object.hash(runtimeType,_this.url,_this.status,_this.contentType,_this.body);
}

@override
String toString() {
  final _this = this as HttpMapLocalRule;
  return 'HttpMapLocalRule(url: ${_this.url}, status: ${_this.status}, contentType: ${_this.contentType}, body: ${_this.body})';
}


}

/// @nodoc
abstract mixin class $HttpMapLocalRuleCopyWith<$Res>  {
  factory $HttpMapLocalRuleCopyWith(HttpMapLocalRule value, $Res Function(HttpMapLocalRule) _then) = _$HttpMapLocalRuleCopyWithImpl;
@useResult
$Res call({
 String url, int status, String contentType, String body
});




}
/// @nodoc
class _$HttpMapLocalRuleCopyWithImpl<$Res>
    implements $HttpMapLocalRuleCopyWith<$Res> {
  _$HttpMapLocalRuleCopyWithImpl(this._self, this._then);

  final HttpMapLocalRule _self;
  final $Res Function(HttpMapLocalRule) _then;

/// Create a copy of HttpMapLocalRule
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? url = null,Object? status = null,Object? contentType = null,Object? body = null,}) {
  return _then(HttpMapLocalRule(
url: null == url ? _self.url : url // ignore: cast_nullable_to_non_nullable
as String,status: null == status ? _self.status : status // ignore: cast_nullable_to_non_nullable
as int,contentType: null == contentType ? _self.contentType : contentType // ignore: cast_nullable_to_non_nullable
as String,body: null == body ? _self.body : body // ignore: cast_nullable_to_non_nullable
as String,
  ));
}

}


/// Adds pattern-matching-related methods to [HttpMapLocalRule].
extension HttpMapLocalRulePatterns on HttpMapLocalRule {
/// A variant of `map` that fallback to returning `orElse`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _HttpMapLocalRule value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _HttpMapLocalRule() when $default != null:
return $default(_that);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// Callbacks receives the raw object, upcasted.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case final Subclass2 value:
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _HttpMapLocalRule value)  $default,){
final _that = this;
switch (_that) {
case _HttpMapLocalRule():
return $default(_that);case _:
  throw StateError('Unexpected subclass');

}
}
/// A variant of `map` that fallback to returning `null`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _HttpMapLocalRule value)?  $default,){
final _that = this;
switch (_that) {
case _HttpMapLocalRule() when $default != null:
return $default(_that);case _:
  return null;

}
}
/// A variant of `when` that fallback to an `orElse` callback.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( String url,  int status,  String contentType,  String body)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _HttpMapLocalRule() when $default != null:
return $default(_that.url,_that.status,_that.contentType,_that.body);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// As opposed to `map`, this offers destructuring.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case Subclass2(:final field2):
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( String url,  int status,  String contentType,  String body)  $default,) {final _that = this;
switch (_that) {
case _HttpMapLocalRule():
return $default(_that.url,_that.status,_that.contentType,_that.body);case _:
  throw StateError('Unexpected subclass');

}
}
/// A variant of `when` that fallback to returning `null`
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( String url,  int status,  String contentType,  String body)?  $default,) {final _that = this;
switch (_that) {
case _HttpMapLocalRule() when $default != null:
return $default(_that.url,_that.status,_that.contentType,_that.body);case _:
  return null;

}
}

}

/// @nodoc
@JsonSerializable()

class _HttpMapLocalRule implements HttpMapLocalRule {
  const _HttpMapLocalRule({required this.url, this.status = 200, this.contentType = 'text/plain; charset=utf-8', this.body = ''});
  factory _HttpMapLocalRule.fromJson(Map<String, dynamic> json) => _$HttpMapLocalRuleFromJson(json);

@override final  String url;
@override@JsonKey() final  int status;
@override@JsonKey() final  String contentType;
@override@JsonKey() final  String body;

/// Create a copy of HttpMapLocalRule
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$HttpMapLocalRuleCopyWith<_HttpMapLocalRule> get copyWith => __$HttpMapLocalRuleCopyWithImpl<_HttpMapLocalRule>(this, _$identity);

@override
Map<String, dynamic> toJson() {
  return _$HttpMapLocalRuleToJson(this, );
}

@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _HttpMapLocalRule&&(identical(other.url, url) || other.url == url)&&(identical(other.status, status) || other.status == status)&&(identical(other.contentType, contentType) || other.contentType == contentType)&&(identical(other.body, body) || other.body == body));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
    return Object.hash(runtimeType,url,status,contentType,body);
}

@override
String toString() {
    return 'HttpMapLocalRule(url: $url, status: $status, contentType: $contentType, body: $body)';
}


}

/// @nodoc
abstract mixin class _$HttpMapLocalRuleCopyWith<$Res> implements $HttpMapLocalRuleCopyWith<$Res> {
  factory _$HttpMapLocalRuleCopyWith(_HttpMapLocalRule value, $Res Function(_HttpMapLocalRule) _then) = __$HttpMapLocalRuleCopyWithImpl;
@override @useResult
$Res call({
 String url, int status, String contentType, String body
});




}
/// @nodoc
class __$HttpMapLocalRuleCopyWithImpl<$Res>
    implements _$HttpMapLocalRuleCopyWith<$Res> {
  __$HttpMapLocalRuleCopyWithImpl(this._self, this._then);

  final _HttpMapLocalRule _self;
  final $Res Function(_HttpMapLocalRule) _then;

/// Create a copy of HttpMapLocalRule
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? url = null,Object? status = null,Object? contentType = null,Object? body = null,}) {
  return _then(_HttpMapLocalRule(
url: null == url ? _self.url : url // ignore: cast_nullable_to_non_nullable
as String,status: null == status ? _self.status : status // ignore: cast_nullable_to_non_nullable
as int,contentType: null == contentType ? _self.contentType : contentType // ignore: cast_nullable_to_non_nullable
as String,body: null == body ? _self.body : body // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

// dart format on
