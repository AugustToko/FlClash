// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint, type=warning, deprecated_member_use, deprecated_member_use_from_same_package
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of '../http_url_rewrite.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
T _$identity<T>(T value) => value;

/// @nodoc
mixin _$HttpUrlRewriteRule {

 String get pattern; HttpUrlRewriteAction get action; String get destination;
/// Create a copy of HttpUrlRewriteRule
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$HttpUrlRewriteRuleCopyWith<HttpUrlRewriteRule> get copyWith => _$HttpUrlRewriteRuleCopyWithImpl<HttpUrlRewriteRule>(this as HttpUrlRewriteRule, _$identity);

  /// Serializes this HttpUrlRewriteRule to a JSON map.
  Map<String, dynamic> toJson();


@override
bool operator ==(Object other) {
  final _this = this as HttpUrlRewriteRule;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is HttpUrlRewriteRule&&(identical(other.pattern, _this.pattern) || other.pattern == _this.pattern)&&(identical(other.action, _this.action) || other.action == _this.action)&&(identical(other.destination, _this.destination) || other.destination == _this.destination));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
  final _this = this as HttpUrlRewriteRule;
  return Object.hash(runtimeType,_this.pattern,_this.action,_this.destination);
}

@override
String toString() {
  final _this = this as HttpUrlRewriteRule;
  return 'HttpUrlRewriteRule(pattern: ${_this.pattern}, action: ${_this.action}, destination: ${_this.destination})';
}


}

/// @nodoc
abstract mixin class $HttpUrlRewriteRuleCopyWith<$Res>  {
  factory $HttpUrlRewriteRuleCopyWith(HttpUrlRewriteRule value, $Res Function(HttpUrlRewriteRule) _then) = _$HttpUrlRewriteRuleCopyWithImpl;
@useResult
$Res call({
 String pattern, HttpUrlRewriteAction action, String destination
});




}
/// @nodoc
class _$HttpUrlRewriteRuleCopyWithImpl<$Res>
    implements $HttpUrlRewriteRuleCopyWith<$Res> {
  _$HttpUrlRewriteRuleCopyWithImpl(this._self, this._then);

  final HttpUrlRewriteRule _self;
  final $Res Function(HttpUrlRewriteRule) _then;

/// Create a copy of HttpUrlRewriteRule
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? pattern = null,Object? action = null,Object? destination = null,}) {
  return _then(HttpUrlRewriteRule(
pattern: null == pattern ? _self.pattern : pattern // ignore: cast_nullable_to_non_nullable
as String,action: null == action ? _self.action : action // ignore: cast_nullable_to_non_nullable
as HttpUrlRewriteAction,destination: null == destination ? _self.destination : destination // ignore: cast_nullable_to_non_nullable
as String,
  ));
}

}


/// Adds pattern-matching-related methods to [HttpUrlRewriteRule].
extension HttpUrlRewriteRulePatterns on HttpUrlRewriteRule {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _HttpUrlRewriteRule value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _HttpUrlRewriteRule() when $default != null:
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

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _HttpUrlRewriteRule value)  $default,){
final _that = this;
switch (_that) {
case _HttpUrlRewriteRule():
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _HttpUrlRewriteRule value)?  $default,){
final _that = this;
switch (_that) {
case _HttpUrlRewriteRule() when $default != null:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( String pattern,  HttpUrlRewriteAction action,  String destination)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _HttpUrlRewriteRule() when $default != null:
return $default(_that.pattern,_that.action,_that.destination);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( String pattern,  HttpUrlRewriteAction action,  String destination)  $default,) {final _that = this;
switch (_that) {
case _HttpUrlRewriteRule():
return $default(_that.pattern,_that.action,_that.destination);case _:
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( String pattern,  HttpUrlRewriteAction action,  String destination)?  $default,) {final _that = this;
switch (_that) {
case _HttpUrlRewriteRule() when $default != null:
return $default(_that.pattern,_that.action,_that.destination);case _:
  return null;

}
}

}

/// @nodoc
@JsonSerializable()

class _HttpUrlRewriteRule implements HttpUrlRewriteRule {
  const _HttpUrlRewriteRule({required this.pattern, required this.action, this.destination = ''});
  factory _HttpUrlRewriteRule.fromJson(Map<String, dynamic> json) => _$HttpUrlRewriteRuleFromJson(json);

@override final  String pattern;
@override final  HttpUrlRewriteAction action;
@override@JsonKey() final  String destination;

/// Create a copy of HttpUrlRewriteRule
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$HttpUrlRewriteRuleCopyWith<_HttpUrlRewriteRule> get copyWith => __$HttpUrlRewriteRuleCopyWithImpl<_HttpUrlRewriteRule>(this, _$identity);

@override
Map<String, dynamic> toJson() {
  return _$HttpUrlRewriteRuleToJson(this, );
}

@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _HttpUrlRewriteRule&&(identical(other.pattern, pattern) || other.pattern == pattern)&&(identical(other.action, action) || other.action == action)&&(identical(other.destination, destination) || other.destination == destination));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode {
    return Object.hash(runtimeType,pattern,action,destination);
}

@override
String toString() {
    return 'HttpUrlRewriteRule(pattern: $pattern, action: $action, destination: $destination)';
}


}

/// @nodoc
abstract mixin class _$HttpUrlRewriteRuleCopyWith<$Res> implements $HttpUrlRewriteRuleCopyWith<$Res> {
  factory _$HttpUrlRewriteRuleCopyWith(_HttpUrlRewriteRule value, $Res Function(_HttpUrlRewriteRule) _then) = __$HttpUrlRewriteRuleCopyWithImpl;
@override @useResult
$Res call({
 String pattern, HttpUrlRewriteAction action, String destination
});




}
/// @nodoc
class __$HttpUrlRewriteRuleCopyWithImpl<$Res>
    implements _$HttpUrlRewriteRuleCopyWith<$Res> {
  __$HttpUrlRewriteRuleCopyWithImpl(this._self, this._then);

  final _HttpUrlRewriteRule _self;
  final $Res Function(_HttpUrlRewriteRule) _then;

/// Create a copy of HttpUrlRewriteRule
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? pattern = null,Object? action = null,Object? destination = null,}) {
  return _then(_HttpUrlRewriteRule(
pattern: null == pattern ? _self.pattern : pattern // ignore: cast_nullable_to_non_nullable
as String,action: null == action ? _self.action : action // ignore: cast_nullable_to_non_nullable
as HttpUrlRewriteAction,destination: null == destination ? _self.destination : destination // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

// dart format on
