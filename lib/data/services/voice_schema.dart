/// The fixed answer shape of the AI quick add (structured output).
/// No category: the user picks it (user's rule 2026-12-21).
class VoiceSchema {
  VoiceSchema._();

  static const types = ['scheduled_event', 'task', 'kpi_task', 'habit'];

  /// Item fields, in answer order.
  static const fields = [
    'type',
    'title',
    'description',
    'logical_date',
    'scheduled_time',
    'duration_minutes',
    'deadline',
    'subject_name',
    'repeat_days',
    'times_per_week',
  ];

  static const _nullable = {
    'description',
    'scheduled_time',
    'duration_minutes',
    'deadline',
    'subject_name',
    'repeat_days',
    'times_per_week',
  };

  static String _kind(String f) => switch (f) {
    'duration_minutes' || 'times_per_week' => 'integer',
    'repeat_days' => 'array',
    _ => 'string',
  };

  /// Gemini `responseSchema` (OpenAPI subset).
  static Map<String, dynamic> gemini({bool withTranscript = false}) {
    Map<String, dynamic> prop(String f) => {
      'type': _kind(f).toUpperCase(),
      if (f == 'type') ...{'format': 'enum', 'enum': types},
      if (f == 'repeat_days') 'items': {'type': 'INTEGER'},
      if (_nullable.contains(f)) 'nullable': true,
    };
    return {
      'type': 'OBJECT',
      'properties': {
        if (withTranscript) 'transcript': {'type': 'STRING'},
        'items': {
          'type': 'ARRAY',
          'items': {
            'type': 'OBJECT',
            'properties': {for (final f in fields) f: prop(f)},
            'required': fields,
            'propertyOrdering': fields,
          },
        },
      },
      'required': [if (withTranscript) 'transcript', 'items'],
      'propertyOrdering': [if (withTranscript) 'transcript', 'items'],
    };
  }

  /// Groq `response_format` with a strict JSON schema.
  static Map<String, dynamic> groq() {
    Map<String, dynamic> prop(String f) {
      final k = _kind(f);
      return {
        'type': _nullable.contains(f) ? [k, 'null'] : k,
        if (f == 'type') 'enum': types,
        if (f == 'repeat_days') 'items': {'type': 'integer'},
      };
    }

    return {
      'type': 'json_schema',
      'json_schema': {
        'name': 'plan_items',
        'strict': true,
        'schema': {
          'type': 'object',
          'properties': {
            'items': {
              'type': 'array',
              'items': {
                'type': 'object',
                'properties': {for (final f in fields) f: prop(f)},
                'required': fields,
                'additionalProperties': false,
              },
            },
          },
          'required': ['items'],
          'additionalProperties': false,
        },
      },
    };
  }
}
