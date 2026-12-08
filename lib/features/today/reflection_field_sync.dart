/// The result of a blur of the reflection field.
sealed class ReflectionBlurAction {
  const ReflectionBlurAction();
}

/// Do nothing. The field and the state agree.
class ReflectionKeep extends ReflectionBlurAction {
  const ReflectionKeep();
}

/// Save [text]. The user changed the field after the focus gain.
class ReflectionSave extends ReflectionBlurAction {
  const ReflectionSave(this.text);
  final String text;
}

/// Put [text] into the field. The user did not change the field, and a
/// newer value came (for example, from the server) during the focus.
class ReflectionShowLatest extends ReflectionBlurAction {
  const ReflectionShowLatest(this.text);
  final String text;
}

/// Keeps the text of the reflection field at the focus gain.
///
/// A new value from the server can come while the field has the focus. The
/// field does not change then, because the user can type. On blur, a save
/// of an unchanged field writes the old text over the new value. Thus this
/// class saves only the text that the user changed after the focus gain.
class ReflectionFieldSync {
  String? _textAtFocus;

  /// Call this when the field gets the focus.
  void onFocusGained(String fieldText) {
    _textAtFocus = fieldText;
  }

  /// Call this when the field loses the focus.
  ///
  /// [fieldText] is the text in the field. [latest] is the reflection in
  /// the state now.
  ReflectionBlurAction onBlur({
    required String fieldText,
    required String latest,
  }) {
    final textAtFocus = _textAtFocus;
    _textAtFocus = null;
    if (fieldText == latest) return const ReflectionKeep();
    // With no recorded focus gain, treat the text as an edit.
    final edited = textAtFocus == null || fieldText != textAtFocus;
    if (edited) return ReflectionSave(fieldText);
    return ReflectionShowLatest(latest);
  }
}
