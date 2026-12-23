// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'error.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// dart format off
T _$identity<T>(T value) => value;
/// @nodoc
mixin _$DocError {

 String get field0;
/// Create a copy of DocError
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$DocErrorCopyWith<DocError> get copyWith => _$DocErrorCopyWithImpl<DocError>(this as DocError, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is DocError&&(identical(other.field0, field0) || other.field0 == field0));
}


@override
int get hashCode => Object.hash(runtimeType,field0);

@override
String toString() {
  return 'DocError(field0: $field0)';
}


}

/// @nodoc
abstract mixin class $DocErrorCopyWith<$Res>  {
  factory $DocErrorCopyWith(DocError value, $Res Function(DocError) _then) = _$DocErrorCopyWithImpl;
@useResult
$Res call({
 String field0
});




}
/// @nodoc
class _$DocErrorCopyWithImpl<$Res>
    implements $DocErrorCopyWith<$Res> {
  _$DocErrorCopyWithImpl(this._self, this._then);

  final DocError _self;
  final $Res Function(DocError) _then;

/// Create a copy of DocError
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? field0 = null,}) {
  return _then(_self.copyWith(
field0: null == field0 ? _self.field0 : field0 // ignore: cast_nullable_to_non_nullable
as String,
  ));
}

}


/// Adds pattern-matching-related methods to [DocError].
extension DocErrorPatterns on DocError {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( DocError_FileNotFound value)?  fileNotFound,TResult Function( DocError_DecodeFailed value)?  decodeFailed,TResult Function( DocError_InvalidQuad value)?  invalidQuad,TResult Function( DocError_PdfBuildFailed value)?  pdfBuildFailed,TResult Function( DocError_IoError value)?  ioError,TResult Function( DocError_CameraFailed value)?  cameraFailed,required TResult orElse(),}){
final _that = this;
switch (_that) {
case DocError_FileNotFound() when fileNotFound != null:
return fileNotFound(_that);case DocError_DecodeFailed() when decodeFailed != null:
return decodeFailed(_that);case DocError_InvalidQuad() when invalidQuad != null:
return invalidQuad(_that);case DocError_PdfBuildFailed() when pdfBuildFailed != null:
return pdfBuildFailed(_that);case DocError_IoError() when ioError != null:
return ioError(_that);case DocError_CameraFailed() when cameraFailed != null:
return cameraFailed(_that);case _:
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

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( DocError_FileNotFound value)  fileNotFound,required TResult Function( DocError_DecodeFailed value)  decodeFailed,required TResult Function( DocError_InvalidQuad value)  invalidQuad,required TResult Function( DocError_PdfBuildFailed value)  pdfBuildFailed,required TResult Function( DocError_IoError value)  ioError,required TResult Function( DocError_CameraFailed value)  cameraFailed,}){
final _that = this;
switch (_that) {
case DocError_FileNotFound():
return fileNotFound(_that);case DocError_DecodeFailed():
return decodeFailed(_that);case DocError_InvalidQuad():
return invalidQuad(_that);case DocError_PdfBuildFailed():
return pdfBuildFailed(_that);case DocError_IoError():
return ioError(_that);case DocError_CameraFailed():
return cameraFailed(_that);}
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( DocError_FileNotFound value)?  fileNotFound,TResult? Function( DocError_DecodeFailed value)?  decodeFailed,TResult? Function( DocError_InvalidQuad value)?  invalidQuad,TResult? Function( DocError_PdfBuildFailed value)?  pdfBuildFailed,TResult? Function( DocError_IoError value)?  ioError,TResult? Function( DocError_CameraFailed value)?  cameraFailed,}){
final _that = this;
switch (_that) {
case DocError_FileNotFound() when fileNotFound != null:
return fileNotFound(_that);case DocError_DecodeFailed() when decodeFailed != null:
return decodeFailed(_that);case DocError_InvalidQuad() when invalidQuad != null:
return invalidQuad(_that);case DocError_PdfBuildFailed() when pdfBuildFailed != null:
return pdfBuildFailed(_that);case DocError_IoError() when ioError != null:
return ioError(_that);case DocError_CameraFailed() when cameraFailed != null:
return cameraFailed(_that);case _:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function( String field0)?  fileNotFound,TResult Function( String field0)?  decodeFailed,TResult Function( String field0)?  invalidQuad,TResult Function( String field0)?  pdfBuildFailed,TResult Function( String field0)?  ioError,TResult Function( String field0)?  cameraFailed,required TResult orElse(),}) {final _that = this;
switch (_that) {
case DocError_FileNotFound() when fileNotFound != null:
return fileNotFound(_that.field0);case DocError_DecodeFailed() when decodeFailed != null:
return decodeFailed(_that.field0);case DocError_InvalidQuad() when invalidQuad != null:
return invalidQuad(_that.field0);case DocError_PdfBuildFailed() when pdfBuildFailed != null:
return pdfBuildFailed(_that.field0);case DocError_IoError() when ioError != null:
return ioError(_that.field0);case DocError_CameraFailed() when cameraFailed != null:
return cameraFailed(_that.field0);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function( String field0)  fileNotFound,required TResult Function( String field0)  decodeFailed,required TResult Function( String field0)  invalidQuad,required TResult Function( String field0)  pdfBuildFailed,required TResult Function( String field0)  ioError,required TResult Function( String field0)  cameraFailed,}) {final _that = this;
switch (_that) {
case DocError_FileNotFound():
return fileNotFound(_that.field0);case DocError_DecodeFailed():
return decodeFailed(_that.field0);case DocError_InvalidQuad():
return invalidQuad(_that.field0);case DocError_PdfBuildFailed():
return pdfBuildFailed(_that.field0);case DocError_IoError():
return ioError(_that.field0);case DocError_CameraFailed():
return cameraFailed(_that.field0);}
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function( String field0)?  fileNotFound,TResult? Function( String field0)?  decodeFailed,TResult? Function( String field0)?  invalidQuad,TResult? Function( String field0)?  pdfBuildFailed,TResult? Function( String field0)?  ioError,TResult? Function( String field0)?  cameraFailed,}) {final _that = this;
switch (_that) {
case DocError_FileNotFound() when fileNotFound != null:
return fileNotFound(_that.field0);case DocError_DecodeFailed() when decodeFailed != null:
return decodeFailed(_that.field0);case DocError_InvalidQuad() when invalidQuad != null:
return invalidQuad(_that.field0);case DocError_PdfBuildFailed() when pdfBuildFailed != null:
return pdfBuildFailed(_that.field0);case DocError_IoError() when ioError != null:
return ioError(_that.field0);case DocError_CameraFailed() when cameraFailed != null:
return cameraFailed(_that.field0);case _:
  return null;

}
}

}

/// @nodoc


class DocError_FileNotFound extends DocError {
  const DocError_FileNotFound(this.field0): super._();
  

@override final  String field0;

/// Create a copy of DocError
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$DocError_FileNotFoundCopyWith<DocError_FileNotFound> get copyWith => _$DocError_FileNotFoundCopyWithImpl<DocError_FileNotFound>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is DocError_FileNotFound&&(identical(other.field0, field0) || other.field0 == field0));
}


@override
int get hashCode => Object.hash(runtimeType,field0);

@override
String toString() {
  return 'DocError.fileNotFound(field0: $field0)';
}


}

/// @nodoc
abstract mixin class $DocError_FileNotFoundCopyWith<$Res> implements $DocErrorCopyWith<$Res> {
  factory $DocError_FileNotFoundCopyWith(DocError_FileNotFound value, $Res Function(DocError_FileNotFound) _then) = _$DocError_FileNotFoundCopyWithImpl;
@override @useResult
$Res call({
 String field0
});




}
/// @nodoc
class _$DocError_FileNotFoundCopyWithImpl<$Res>
    implements $DocError_FileNotFoundCopyWith<$Res> {
  _$DocError_FileNotFoundCopyWithImpl(this._self, this._then);

  final DocError_FileNotFound _self;
  final $Res Function(DocError_FileNotFound) _then;

/// Create a copy of DocError
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? field0 = null,}) {
  return _then(DocError_FileNotFound(
null == field0 ? _self.field0 : field0 // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class DocError_DecodeFailed extends DocError {
  const DocError_DecodeFailed(this.field0): super._();
  

@override final  String field0;

/// Create a copy of DocError
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$DocError_DecodeFailedCopyWith<DocError_DecodeFailed> get copyWith => _$DocError_DecodeFailedCopyWithImpl<DocError_DecodeFailed>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is DocError_DecodeFailed&&(identical(other.field0, field0) || other.field0 == field0));
}


@override
int get hashCode => Object.hash(runtimeType,field0);

@override
String toString() {
  return 'DocError.decodeFailed(field0: $field0)';
}


}

/// @nodoc
abstract mixin class $DocError_DecodeFailedCopyWith<$Res> implements $DocErrorCopyWith<$Res> {
  factory $DocError_DecodeFailedCopyWith(DocError_DecodeFailed value, $Res Function(DocError_DecodeFailed) _then) = _$DocError_DecodeFailedCopyWithImpl;
@override @useResult
$Res call({
 String field0
});




}
/// @nodoc
class _$DocError_DecodeFailedCopyWithImpl<$Res>
    implements $DocError_DecodeFailedCopyWith<$Res> {
  _$DocError_DecodeFailedCopyWithImpl(this._self, this._then);

  final DocError_DecodeFailed _self;
  final $Res Function(DocError_DecodeFailed) _then;

/// Create a copy of DocError
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? field0 = null,}) {
  return _then(DocError_DecodeFailed(
null == field0 ? _self.field0 : field0 // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class DocError_InvalidQuad extends DocError {
  const DocError_InvalidQuad(this.field0): super._();
  

@override final  String field0;

/// Create a copy of DocError
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$DocError_InvalidQuadCopyWith<DocError_InvalidQuad> get copyWith => _$DocError_InvalidQuadCopyWithImpl<DocError_InvalidQuad>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is DocError_InvalidQuad&&(identical(other.field0, field0) || other.field0 == field0));
}


@override
int get hashCode => Object.hash(runtimeType,field0);

@override
String toString() {
  return 'DocError.invalidQuad(field0: $field0)';
}


}

/// @nodoc
abstract mixin class $DocError_InvalidQuadCopyWith<$Res> implements $DocErrorCopyWith<$Res> {
  factory $DocError_InvalidQuadCopyWith(DocError_InvalidQuad value, $Res Function(DocError_InvalidQuad) _then) = _$DocError_InvalidQuadCopyWithImpl;
@override @useResult
$Res call({
 String field0
});




}
/// @nodoc
class _$DocError_InvalidQuadCopyWithImpl<$Res>
    implements $DocError_InvalidQuadCopyWith<$Res> {
  _$DocError_InvalidQuadCopyWithImpl(this._self, this._then);

  final DocError_InvalidQuad _self;
  final $Res Function(DocError_InvalidQuad) _then;

/// Create a copy of DocError
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? field0 = null,}) {
  return _then(DocError_InvalidQuad(
null == field0 ? _self.field0 : field0 // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class DocError_PdfBuildFailed extends DocError {
  const DocError_PdfBuildFailed(this.field0): super._();
  

@override final  String field0;

/// Create a copy of DocError
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$DocError_PdfBuildFailedCopyWith<DocError_PdfBuildFailed> get copyWith => _$DocError_PdfBuildFailedCopyWithImpl<DocError_PdfBuildFailed>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is DocError_PdfBuildFailed&&(identical(other.field0, field0) || other.field0 == field0));
}


@override
int get hashCode => Object.hash(runtimeType,field0);

@override
String toString() {
  return 'DocError.pdfBuildFailed(field0: $field0)';
}


}

/// @nodoc
abstract mixin class $DocError_PdfBuildFailedCopyWith<$Res> implements $DocErrorCopyWith<$Res> {
  factory $DocError_PdfBuildFailedCopyWith(DocError_PdfBuildFailed value, $Res Function(DocError_PdfBuildFailed) _then) = _$DocError_PdfBuildFailedCopyWithImpl;
@override @useResult
$Res call({
 String field0
});




}
/// @nodoc
class _$DocError_PdfBuildFailedCopyWithImpl<$Res>
    implements $DocError_PdfBuildFailedCopyWith<$Res> {
  _$DocError_PdfBuildFailedCopyWithImpl(this._self, this._then);

  final DocError_PdfBuildFailed _self;
  final $Res Function(DocError_PdfBuildFailed) _then;

/// Create a copy of DocError
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? field0 = null,}) {
  return _then(DocError_PdfBuildFailed(
null == field0 ? _self.field0 : field0 // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class DocError_IoError extends DocError {
  const DocError_IoError(this.field0): super._();
  

@override final  String field0;

/// Create a copy of DocError
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$DocError_IoErrorCopyWith<DocError_IoError> get copyWith => _$DocError_IoErrorCopyWithImpl<DocError_IoError>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is DocError_IoError&&(identical(other.field0, field0) || other.field0 == field0));
}


@override
int get hashCode => Object.hash(runtimeType,field0);

@override
String toString() {
  return 'DocError.ioError(field0: $field0)';
}


}

/// @nodoc
abstract mixin class $DocError_IoErrorCopyWith<$Res> implements $DocErrorCopyWith<$Res> {
  factory $DocError_IoErrorCopyWith(DocError_IoError value, $Res Function(DocError_IoError) _then) = _$DocError_IoErrorCopyWithImpl;
@override @useResult
$Res call({
 String field0
});




}
/// @nodoc
class _$DocError_IoErrorCopyWithImpl<$Res>
    implements $DocError_IoErrorCopyWith<$Res> {
  _$DocError_IoErrorCopyWithImpl(this._self, this._then);

  final DocError_IoError _self;
  final $Res Function(DocError_IoError) _then;

/// Create a copy of DocError
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? field0 = null,}) {
  return _then(DocError_IoError(
null == field0 ? _self.field0 : field0 // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class DocError_CameraFailed extends DocError {
  const DocError_CameraFailed(this.field0): super._();
  

@override final  String field0;

/// Create a copy of DocError
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$DocError_CameraFailedCopyWith<DocError_CameraFailed> get copyWith => _$DocError_CameraFailedCopyWithImpl<DocError_CameraFailed>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is DocError_CameraFailed&&(identical(other.field0, field0) || other.field0 == field0));
}


@override
int get hashCode => Object.hash(runtimeType,field0);

@override
String toString() {
  return 'DocError.cameraFailed(field0: $field0)';
}


}

/// @nodoc
abstract mixin class $DocError_CameraFailedCopyWith<$Res> implements $DocErrorCopyWith<$Res> {
  factory $DocError_CameraFailedCopyWith(DocError_CameraFailed value, $Res Function(DocError_CameraFailed) _then) = _$DocError_CameraFailedCopyWithImpl;
@override @useResult
$Res call({
 String field0
});




}
/// @nodoc
class _$DocError_CameraFailedCopyWithImpl<$Res>
    implements $DocError_CameraFailedCopyWith<$Res> {
  _$DocError_CameraFailedCopyWithImpl(this._self, this._then);

  final DocError_CameraFailed _self;
  final $Res Function(DocError_CameraFailed) _then;

/// Create a copy of DocError
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? field0 = null,}) {
  return _then(DocError_CameraFailed(
null == field0 ? _self.field0 : field0 // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

// dart format on
