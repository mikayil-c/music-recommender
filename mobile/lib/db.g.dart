// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'db.dart';

// ignore_for_file: type=lint
class $ListenEventsTable extends ListenEvents
    with TableInfo<$ListenEventsTable, ListenEvent> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ListenEventsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _eventIdMeta = const VerificationMeta(
    'eventId',
  );
  @override
  late final GeneratedColumn<String> eventId = GeneratedColumn<String>(
    'event_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _userIdMeta = const VerificationMeta('userId');
  @override
  late final GeneratedColumn<String> userId = GeneratedColumn<String>(
    'user_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _trackIdMeta = const VerificationMeta(
    'trackId',
  );
  @override
  late final GeneratedColumn<String> trackId = GeneratedColumn<String>(
    'track_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _startedAtMeta = const VerificationMeta(
    'startedAt',
  );
  @override
  late final GeneratedColumn<String> startedAt = GeneratedColumn<String>(
    'started_at',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _listenedMsMeta = const VerificationMeta(
    'listenedMs',
  );
  @override
  late final GeneratedColumn<int> listenedMs = GeneratedColumn<int>(
    'listened_ms',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _durationMsMeta = const VerificationMeta(
    'durationMs',
  );
  @override
  late final GeneratedColumn<int> durationMs = GeneratedColumn<int>(
    'duration_ms',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _completionRatioMeta = const VerificationMeta(
    'completionRatio',
  );
  @override
  late final GeneratedColumn<double> completionRatio = GeneratedColumn<double>(
    'completion_ratio',
    aliasedName,
    false,
    type: DriftSqlType.double,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _actionMeta = const VerificationMeta('action');
  @override
  late final GeneratedColumn<String> action = GeneratedColumn<String>(
    'action',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _sourceMeta = const VerificationMeta('source');
  @override
  late final GeneratedColumn<String> source = GeneratedColumn<String>(
    'source',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _sessionIdMeta = const VerificationMeta(
    'sessionId',
  );
  @override
  late final GeneratedColumn<String> sessionId = GeneratedColumn<String>(
    'session_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    eventId,
    userId,
    trackId,
    startedAt,
    listenedMs,
    durationMs,
    completionRatio,
    action,
    source,
    sessionId,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'listen_events';
  @override
  VerificationContext validateIntegrity(
    Insertable<ListenEvent> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('event_id')) {
      context.handle(
        _eventIdMeta,
        eventId.isAcceptableOrUnknown(data['event_id']!, _eventIdMeta),
      );
    } else if (isInserting) {
      context.missing(_eventIdMeta);
    }
    if (data.containsKey('user_id')) {
      context.handle(
        _userIdMeta,
        userId.isAcceptableOrUnknown(data['user_id']!, _userIdMeta),
      );
    } else if (isInserting) {
      context.missing(_userIdMeta);
    }
    if (data.containsKey('track_id')) {
      context.handle(
        _trackIdMeta,
        trackId.isAcceptableOrUnknown(data['track_id']!, _trackIdMeta),
      );
    } else if (isInserting) {
      context.missing(_trackIdMeta);
    }
    if (data.containsKey('started_at')) {
      context.handle(
        _startedAtMeta,
        startedAt.isAcceptableOrUnknown(data['started_at']!, _startedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_startedAtMeta);
    }
    if (data.containsKey('listened_ms')) {
      context.handle(
        _listenedMsMeta,
        listenedMs.isAcceptableOrUnknown(data['listened_ms']!, _listenedMsMeta),
      );
    } else if (isInserting) {
      context.missing(_listenedMsMeta);
    }
    if (data.containsKey('duration_ms')) {
      context.handle(
        _durationMsMeta,
        durationMs.isAcceptableOrUnknown(data['duration_ms']!, _durationMsMeta),
      );
    } else if (isInserting) {
      context.missing(_durationMsMeta);
    }
    if (data.containsKey('completion_ratio')) {
      context.handle(
        _completionRatioMeta,
        completionRatio.isAcceptableOrUnknown(
          data['completion_ratio']!,
          _completionRatioMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_completionRatioMeta);
    }
    if (data.containsKey('action')) {
      context.handle(
        _actionMeta,
        action.isAcceptableOrUnknown(data['action']!, _actionMeta),
      );
    } else if (isInserting) {
      context.missing(_actionMeta);
    }
    if (data.containsKey('source')) {
      context.handle(
        _sourceMeta,
        source.isAcceptableOrUnknown(data['source']!, _sourceMeta),
      );
    } else if (isInserting) {
      context.missing(_sourceMeta);
    }
    if (data.containsKey('session_id')) {
      context.handle(
        _sessionIdMeta,
        sessionId.isAcceptableOrUnknown(data['session_id']!, _sessionIdMeta),
      );
    } else if (isInserting) {
      context.missing(_sessionIdMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {eventId};
  @override
  ListenEvent map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ListenEvent(
      eventId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}event_id'],
      )!,
      userId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}user_id'],
      )!,
      trackId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}track_id'],
      )!,
      startedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}started_at'],
      )!,
      listenedMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}listened_ms'],
      )!,
      durationMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}duration_ms'],
      )!,
      completionRatio: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}completion_ratio'],
      )!,
      action: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}action'],
      )!,
      source: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}source'],
      )!,
      sessionId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}session_id'],
      )!,
    );
  }

  @override
  $ListenEventsTable createAlias(String alias) {
    return $ListenEventsTable(attachedDatabase, alias);
  }
}

class ListenEvent extends DataClass implements Insertable<ListenEvent> {
  final String eventId;
  final String userId;
  final String trackId;
  final String startedAt;
  final int listenedMs;
  final int durationMs;
  final double completionRatio;
  final String action;
  final String source;
  final String sessionId;
  const ListenEvent({
    required this.eventId,
    required this.userId,
    required this.trackId,
    required this.startedAt,
    required this.listenedMs,
    required this.durationMs,
    required this.completionRatio,
    required this.action,
    required this.source,
    required this.sessionId,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['event_id'] = Variable<String>(eventId);
    map['user_id'] = Variable<String>(userId);
    map['track_id'] = Variable<String>(trackId);
    map['started_at'] = Variable<String>(startedAt);
    map['listened_ms'] = Variable<int>(listenedMs);
    map['duration_ms'] = Variable<int>(durationMs);
    map['completion_ratio'] = Variable<double>(completionRatio);
    map['action'] = Variable<String>(action);
    map['source'] = Variable<String>(source);
    map['session_id'] = Variable<String>(sessionId);
    return map;
  }

  ListenEventsCompanion toCompanion(bool nullToAbsent) {
    return ListenEventsCompanion(
      eventId: Value(eventId),
      userId: Value(userId),
      trackId: Value(trackId),
      startedAt: Value(startedAt),
      listenedMs: Value(listenedMs),
      durationMs: Value(durationMs),
      completionRatio: Value(completionRatio),
      action: Value(action),
      source: Value(source),
      sessionId: Value(sessionId),
    );
  }

  factory ListenEvent.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ListenEvent(
      eventId: serializer.fromJson<String>(json['eventId']),
      userId: serializer.fromJson<String>(json['userId']),
      trackId: serializer.fromJson<String>(json['trackId']),
      startedAt: serializer.fromJson<String>(json['startedAt']),
      listenedMs: serializer.fromJson<int>(json['listenedMs']),
      durationMs: serializer.fromJson<int>(json['durationMs']),
      completionRatio: serializer.fromJson<double>(json['completionRatio']),
      action: serializer.fromJson<String>(json['action']),
      source: serializer.fromJson<String>(json['source']),
      sessionId: serializer.fromJson<String>(json['sessionId']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'eventId': serializer.toJson<String>(eventId),
      'userId': serializer.toJson<String>(userId),
      'trackId': serializer.toJson<String>(trackId),
      'startedAt': serializer.toJson<String>(startedAt),
      'listenedMs': serializer.toJson<int>(listenedMs),
      'durationMs': serializer.toJson<int>(durationMs),
      'completionRatio': serializer.toJson<double>(completionRatio),
      'action': serializer.toJson<String>(action),
      'source': serializer.toJson<String>(source),
      'sessionId': serializer.toJson<String>(sessionId),
    };
  }

  ListenEvent copyWith({
    String? eventId,
    String? userId,
    String? trackId,
    String? startedAt,
    int? listenedMs,
    int? durationMs,
    double? completionRatio,
    String? action,
    String? source,
    String? sessionId,
  }) => ListenEvent(
    eventId: eventId ?? this.eventId,
    userId: userId ?? this.userId,
    trackId: trackId ?? this.trackId,
    startedAt: startedAt ?? this.startedAt,
    listenedMs: listenedMs ?? this.listenedMs,
    durationMs: durationMs ?? this.durationMs,
    completionRatio: completionRatio ?? this.completionRatio,
    action: action ?? this.action,
    source: source ?? this.source,
    sessionId: sessionId ?? this.sessionId,
  );
  ListenEvent copyWithCompanion(ListenEventsCompanion data) {
    return ListenEvent(
      eventId: data.eventId.present ? data.eventId.value : this.eventId,
      userId: data.userId.present ? data.userId.value : this.userId,
      trackId: data.trackId.present ? data.trackId.value : this.trackId,
      startedAt: data.startedAt.present ? data.startedAt.value : this.startedAt,
      listenedMs: data.listenedMs.present
          ? data.listenedMs.value
          : this.listenedMs,
      durationMs: data.durationMs.present
          ? data.durationMs.value
          : this.durationMs,
      completionRatio: data.completionRatio.present
          ? data.completionRatio.value
          : this.completionRatio,
      action: data.action.present ? data.action.value : this.action,
      source: data.source.present ? data.source.value : this.source,
      sessionId: data.sessionId.present ? data.sessionId.value : this.sessionId,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ListenEvent(')
          ..write('eventId: $eventId, ')
          ..write('userId: $userId, ')
          ..write('trackId: $trackId, ')
          ..write('startedAt: $startedAt, ')
          ..write('listenedMs: $listenedMs, ')
          ..write('durationMs: $durationMs, ')
          ..write('completionRatio: $completionRatio, ')
          ..write('action: $action, ')
          ..write('source: $source, ')
          ..write('sessionId: $sessionId')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    eventId,
    userId,
    trackId,
    startedAt,
    listenedMs,
    durationMs,
    completionRatio,
    action,
    source,
    sessionId,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ListenEvent &&
          other.eventId == this.eventId &&
          other.userId == this.userId &&
          other.trackId == this.trackId &&
          other.startedAt == this.startedAt &&
          other.listenedMs == this.listenedMs &&
          other.durationMs == this.durationMs &&
          other.completionRatio == this.completionRatio &&
          other.action == this.action &&
          other.source == this.source &&
          other.sessionId == this.sessionId);
}

class ListenEventsCompanion extends UpdateCompanion<ListenEvent> {
  final Value<String> eventId;
  final Value<String> userId;
  final Value<String> trackId;
  final Value<String> startedAt;
  final Value<int> listenedMs;
  final Value<int> durationMs;
  final Value<double> completionRatio;
  final Value<String> action;
  final Value<String> source;
  final Value<String> sessionId;
  final Value<int> rowid;
  const ListenEventsCompanion({
    this.eventId = const Value.absent(),
    this.userId = const Value.absent(),
    this.trackId = const Value.absent(),
    this.startedAt = const Value.absent(),
    this.listenedMs = const Value.absent(),
    this.durationMs = const Value.absent(),
    this.completionRatio = const Value.absent(),
    this.action = const Value.absent(),
    this.source = const Value.absent(),
    this.sessionId = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ListenEventsCompanion.insert({
    required String eventId,
    required String userId,
    required String trackId,
    required String startedAt,
    required int listenedMs,
    required int durationMs,
    required double completionRatio,
    required String action,
    required String source,
    required String sessionId,
    this.rowid = const Value.absent(),
  }) : eventId = Value(eventId),
       userId = Value(userId),
       trackId = Value(trackId),
       startedAt = Value(startedAt),
       listenedMs = Value(listenedMs),
       durationMs = Value(durationMs),
       completionRatio = Value(completionRatio),
       action = Value(action),
       source = Value(source),
       sessionId = Value(sessionId);
  static Insertable<ListenEvent> custom({
    Expression<String>? eventId,
    Expression<String>? userId,
    Expression<String>? trackId,
    Expression<String>? startedAt,
    Expression<int>? listenedMs,
    Expression<int>? durationMs,
    Expression<double>? completionRatio,
    Expression<String>? action,
    Expression<String>? source,
    Expression<String>? sessionId,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (eventId != null) 'event_id': eventId,
      if (userId != null) 'user_id': userId,
      if (trackId != null) 'track_id': trackId,
      if (startedAt != null) 'started_at': startedAt,
      if (listenedMs != null) 'listened_ms': listenedMs,
      if (durationMs != null) 'duration_ms': durationMs,
      if (completionRatio != null) 'completion_ratio': completionRatio,
      if (action != null) 'action': action,
      if (source != null) 'source': source,
      if (sessionId != null) 'session_id': sessionId,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ListenEventsCompanion copyWith({
    Value<String>? eventId,
    Value<String>? userId,
    Value<String>? trackId,
    Value<String>? startedAt,
    Value<int>? listenedMs,
    Value<int>? durationMs,
    Value<double>? completionRatio,
    Value<String>? action,
    Value<String>? source,
    Value<String>? sessionId,
    Value<int>? rowid,
  }) {
    return ListenEventsCompanion(
      eventId: eventId ?? this.eventId,
      userId: userId ?? this.userId,
      trackId: trackId ?? this.trackId,
      startedAt: startedAt ?? this.startedAt,
      listenedMs: listenedMs ?? this.listenedMs,
      durationMs: durationMs ?? this.durationMs,
      completionRatio: completionRatio ?? this.completionRatio,
      action: action ?? this.action,
      source: source ?? this.source,
      sessionId: sessionId ?? this.sessionId,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (eventId.present) {
      map['event_id'] = Variable<String>(eventId.value);
    }
    if (userId.present) {
      map['user_id'] = Variable<String>(userId.value);
    }
    if (trackId.present) {
      map['track_id'] = Variable<String>(trackId.value);
    }
    if (startedAt.present) {
      map['started_at'] = Variable<String>(startedAt.value);
    }
    if (listenedMs.present) {
      map['listened_ms'] = Variable<int>(listenedMs.value);
    }
    if (durationMs.present) {
      map['duration_ms'] = Variable<int>(durationMs.value);
    }
    if (completionRatio.present) {
      map['completion_ratio'] = Variable<double>(completionRatio.value);
    }
    if (action.present) {
      map['action'] = Variable<String>(action.value);
    }
    if (source.present) {
      map['source'] = Variable<String>(source.value);
    }
    if (sessionId.present) {
      map['session_id'] = Variable<String>(sessionId.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ListenEventsCompanion(')
          ..write('eventId: $eventId, ')
          ..write('userId: $userId, ')
          ..write('trackId: $trackId, ')
          ..write('startedAt: $startedAt, ')
          ..write('listenedMs: $listenedMs, ')
          ..write('durationMs: $durationMs, ')
          ..write('completionRatio: $completionRatio, ')
          ..write('action: $action, ')
          ..write('source: $source, ')
          ..write('sessionId: $sessionId, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $LikedTracksTable extends LikedTracks
    with TableInfo<$LikedTracksTable, LikedTrack> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $LikedTracksTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _trackIdMeta = const VerificationMeta(
    'trackId',
  );
  @override
  late final GeneratedColumn<String> trackId = GeneratedColumn<String>(
    'track_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _trackNameMeta = const VerificationMeta(
    'trackName',
  );
  @override
  late final GeneratedColumn<String> trackName = GeneratedColumn<String>(
    'track_name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _trackArtistMeta = const VerificationMeta(
    'trackArtist',
  );
  @override
  late final GeneratedColumn<String> trackArtist = GeneratedColumn<String>(
    'track_artist',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _playlistGenreMeta = const VerificationMeta(
    'playlistGenre',
  );
  @override
  late final GeneratedColumn<String> playlistGenre = GeneratedColumn<String>(
    'playlist_genre',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _durationMsMeta = const VerificationMeta(
    'durationMs',
  );
  @override
  late final GeneratedColumn<int> durationMs = GeneratedColumn<int>(
    'duration_ms',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _likedAtMeta = const VerificationMeta(
    'likedAt',
  );
  @override
  late final GeneratedColumn<String> likedAt = GeneratedColumn<String>(
    'liked_at',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    trackId,
    trackName,
    trackArtist,
    playlistGenre,
    durationMs,
    likedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'liked_tracks';
  @override
  VerificationContext validateIntegrity(
    Insertable<LikedTrack> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('track_id')) {
      context.handle(
        _trackIdMeta,
        trackId.isAcceptableOrUnknown(data['track_id']!, _trackIdMeta),
      );
    } else if (isInserting) {
      context.missing(_trackIdMeta);
    }
    if (data.containsKey('track_name')) {
      context.handle(
        _trackNameMeta,
        trackName.isAcceptableOrUnknown(data['track_name']!, _trackNameMeta),
      );
    } else if (isInserting) {
      context.missing(_trackNameMeta);
    }
    if (data.containsKey('track_artist')) {
      context.handle(
        _trackArtistMeta,
        trackArtist.isAcceptableOrUnknown(
          data['track_artist']!,
          _trackArtistMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_trackArtistMeta);
    }
    if (data.containsKey('playlist_genre')) {
      context.handle(
        _playlistGenreMeta,
        playlistGenre.isAcceptableOrUnknown(
          data['playlist_genre']!,
          _playlistGenreMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_playlistGenreMeta);
    }
    if (data.containsKey('duration_ms')) {
      context.handle(
        _durationMsMeta,
        durationMs.isAcceptableOrUnknown(data['duration_ms']!, _durationMsMeta),
      );
    } else if (isInserting) {
      context.missing(_durationMsMeta);
    }
    if (data.containsKey('liked_at')) {
      context.handle(
        _likedAtMeta,
        likedAt.isAcceptableOrUnknown(data['liked_at']!, _likedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_likedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {trackId};
  @override
  LikedTrack map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return LikedTrack(
      trackId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}track_id'],
      )!,
      trackName: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}track_name'],
      )!,
      trackArtist: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}track_artist'],
      )!,
      playlistGenre: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}playlist_genre'],
      )!,
      durationMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}duration_ms'],
      )!,
      likedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}liked_at'],
      )!,
    );
  }

  @override
  $LikedTracksTable createAlias(String alias) {
    return $LikedTracksTable(attachedDatabase, alias);
  }
}

class LikedTrack extends DataClass implements Insertable<LikedTrack> {
  final String trackId;
  final String trackName;
  final String trackArtist;
  final String playlistGenre;
  final int durationMs;
  final String likedAt;
  const LikedTrack({
    required this.trackId,
    required this.trackName,
    required this.trackArtist,
    required this.playlistGenre,
    required this.durationMs,
    required this.likedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['track_id'] = Variable<String>(trackId);
    map['track_name'] = Variable<String>(trackName);
    map['track_artist'] = Variable<String>(trackArtist);
    map['playlist_genre'] = Variable<String>(playlistGenre);
    map['duration_ms'] = Variable<int>(durationMs);
    map['liked_at'] = Variable<String>(likedAt);
    return map;
  }

  LikedTracksCompanion toCompanion(bool nullToAbsent) {
    return LikedTracksCompanion(
      trackId: Value(trackId),
      trackName: Value(trackName),
      trackArtist: Value(trackArtist),
      playlistGenre: Value(playlistGenre),
      durationMs: Value(durationMs),
      likedAt: Value(likedAt),
    );
  }

  factory LikedTrack.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return LikedTrack(
      trackId: serializer.fromJson<String>(json['trackId']),
      trackName: serializer.fromJson<String>(json['trackName']),
      trackArtist: serializer.fromJson<String>(json['trackArtist']),
      playlistGenre: serializer.fromJson<String>(json['playlistGenre']),
      durationMs: serializer.fromJson<int>(json['durationMs']),
      likedAt: serializer.fromJson<String>(json['likedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'trackId': serializer.toJson<String>(trackId),
      'trackName': serializer.toJson<String>(trackName),
      'trackArtist': serializer.toJson<String>(trackArtist),
      'playlistGenre': serializer.toJson<String>(playlistGenre),
      'durationMs': serializer.toJson<int>(durationMs),
      'likedAt': serializer.toJson<String>(likedAt),
    };
  }

  LikedTrack copyWith({
    String? trackId,
    String? trackName,
    String? trackArtist,
    String? playlistGenre,
    int? durationMs,
    String? likedAt,
  }) => LikedTrack(
    trackId: trackId ?? this.trackId,
    trackName: trackName ?? this.trackName,
    trackArtist: trackArtist ?? this.trackArtist,
    playlistGenre: playlistGenre ?? this.playlistGenre,
    durationMs: durationMs ?? this.durationMs,
    likedAt: likedAt ?? this.likedAt,
  );
  LikedTrack copyWithCompanion(LikedTracksCompanion data) {
    return LikedTrack(
      trackId: data.trackId.present ? data.trackId.value : this.trackId,
      trackName: data.trackName.present ? data.trackName.value : this.trackName,
      trackArtist: data.trackArtist.present
          ? data.trackArtist.value
          : this.trackArtist,
      playlistGenre: data.playlistGenre.present
          ? data.playlistGenre.value
          : this.playlistGenre,
      durationMs: data.durationMs.present
          ? data.durationMs.value
          : this.durationMs,
      likedAt: data.likedAt.present ? data.likedAt.value : this.likedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('LikedTrack(')
          ..write('trackId: $trackId, ')
          ..write('trackName: $trackName, ')
          ..write('trackArtist: $trackArtist, ')
          ..write('playlistGenre: $playlistGenre, ')
          ..write('durationMs: $durationMs, ')
          ..write('likedAt: $likedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    trackId,
    trackName,
    trackArtist,
    playlistGenre,
    durationMs,
    likedAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is LikedTrack &&
          other.trackId == this.trackId &&
          other.trackName == this.trackName &&
          other.trackArtist == this.trackArtist &&
          other.playlistGenre == this.playlistGenre &&
          other.durationMs == this.durationMs &&
          other.likedAt == this.likedAt);
}

class LikedTracksCompanion extends UpdateCompanion<LikedTrack> {
  final Value<String> trackId;
  final Value<String> trackName;
  final Value<String> trackArtist;
  final Value<String> playlistGenre;
  final Value<int> durationMs;
  final Value<String> likedAt;
  final Value<int> rowid;
  const LikedTracksCompanion({
    this.trackId = const Value.absent(),
    this.trackName = const Value.absent(),
    this.trackArtist = const Value.absent(),
    this.playlistGenre = const Value.absent(),
    this.durationMs = const Value.absent(),
    this.likedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  LikedTracksCompanion.insert({
    required String trackId,
    required String trackName,
    required String trackArtist,
    required String playlistGenre,
    required int durationMs,
    required String likedAt,
    this.rowid = const Value.absent(),
  }) : trackId = Value(trackId),
       trackName = Value(trackName),
       trackArtist = Value(trackArtist),
       playlistGenre = Value(playlistGenre),
       durationMs = Value(durationMs),
       likedAt = Value(likedAt);
  static Insertable<LikedTrack> custom({
    Expression<String>? trackId,
    Expression<String>? trackName,
    Expression<String>? trackArtist,
    Expression<String>? playlistGenre,
    Expression<int>? durationMs,
    Expression<String>? likedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (trackId != null) 'track_id': trackId,
      if (trackName != null) 'track_name': trackName,
      if (trackArtist != null) 'track_artist': trackArtist,
      if (playlistGenre != null) 'playlist_genre': playlistGenre,
      if (durationMs != null) 'duration_ms': durationMs,
      if (likedAt != null) 'liked_at': likedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  LikedTracksCompanion copyWith({
    Value<String>? trackId,
    Value<String>? trackName,
    Value<String>? trackArtist,
    Value<String>? playlistGenre,
    Value<int>? durationMs,
    Value<String>? likedAt,
    Value<int>? rowid,
  }) {
    return LikedTracksCompanion(
      trackId: trackId ?? this.trackId,
      trackName: trackName ?? this.trackName,
      trackArtist: trackArtist ?? this.trackArtist,
      playlistGenre: playlistGenre ?? this.playlistGenre,
      durationMs: durationMs ?? this.durationMs,
      likedAt: likedAt ?? this.likedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (trackId.present) {
      map['track_id'] = Variable<String>(trackId.value);
    }
    if (trackName.present) {
      map['track_name'] = Variable<String>(trackName.value);
    }
    if (trackArtist.present) {
      map['track_artist'] = Variable<String>(trackArtist.value);
    }
    if (playlistGenre.present) {
      map['playlist_genre'] = Variable<String>(playlistGenre.value);
    }
    if (durationMs.present) {
      map['duration_ms'] = Variable<int>(durationMs.value);
    }
    if (likedAt.present) {
      map['liked_at'] = Variable<String>(likedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('LikedTracksCompanion(')
          ..write('trackId: $trackId, ')
          ..write('trackName: $trackName, ')
          ..write('trackArtist: $trackArtist, ')
          ..write('playlistGenre: $playlistGenre, ')
          ..write('durationMs: $durationMs, ')
          ..write('likedAt: $likedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $SettingsTable extends Settings
    with TableInfo<$SettingsTable, SettingRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $SettingsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(1),
  );
  static const VerificationMeta _favoriteGenresMeta = const VerificationMeta(
    'favoriteGenres',
  );
  @override
  late final GeneratedColumn<String> favoriteGenres = GeneratedColumn<String>(
    'favorite_genres',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _backendUrlMeta = const VerificationMeta(
    'backendUrl',
  );
  @override
  late final GeneratedColumn<String> backendUrl = GeneratedColumn<String>(
    'backend_url',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _speedMultiplierMeta = const VerificationMeta(
    'speedMultiplier',
  );
  @override
  late final GeneratedColumn<int> speedMultiplier = GeneratedColumn<int>(
    'speed_multiplier',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(1),
  );
  static const VerificationMeta _userIdMeta = const VerificationMeta('userId');
  @override
  late final GeneratedColumn<String> userId = GeneratedColumn<String>(
    'user_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    favoriteGenres,
    backendUrl,
    speedMultiplier,
    userId,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'settings';
  @override
  VerificationContext validateIntegrity(
    Insertable<SettingRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('favorite_genres')) {
      context.handle(
        _favoriteGenresMeta,
        favoriteGenres.isAcceptableOrUnknown(
          data['favorite_genres']!,
          _favoriteGenresMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_favoriteGenresMeta);
    }
    if (data.containsKey('backend_url')) {
      context.handle(
        _backendUrlMeta,
        backendUrl.isAcceptableOrUnknown(data['backend_url']!, _backendUrlMeta),
      );
    } else if (isInserting) {
      context.missing(_backendUrlMeta);
    }
    if (data.containsKey('speed_multiplier')) {
      context.handle(
        _speedMultiplierMeta,
        speedMultiplier.isAcceptableOrUnknown(
          data['speed_multiplier']!,
          _speedMultiplierMeta,
        ),
      );
    }
    if (data.containsKey('user_id')) {
      context.handle(
        _userIdMeta,
        userId.isAcceptableOrUnknown(data['user_id']!, _userIdMeta),
      );
    } else if (isInserting) {
      context.missing(_userIdMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  SettingRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return SettingRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      favoriteGenres: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}favorite_genres'],
      )!,
      backendUrl: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}backend_url'],
      )!,
      speedMultiplier: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}speed_multiplier'],
      )!,
      userId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}user_id'],
      )!,
    );
  }

  @override
  $SettingsTable createAlias(String alias) {
    return $SettingsTable(attachedDatabase, alias);
  }
}

class SettingRow extends DataClass implements Insertable<SettingRow> {
  final int id;
  final String favoriteGenres;
  final String backendUrl;
  final int speedMultiplier;
  final String userId;
  const SettingRow({
    required this.id,
    required this.favoriteGenres,
    required this.backendUrl,
    required this.speedMultiplier,
    required this.userId,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['favorite_genres'] = Variable<String>(favoriteGenres);
    map['backend_url'] = Variable<String>(backendUrl);
    map['speed_multiplier'] = Variable<int>(speedMultiplier);
    map['user_id'] = Variable<String>(userId);
    return map;
  }

  SettingsCompanion toCompanion(bool nullToAbsent) {
    return SettingsCompanion(
      id: Value(id),
      favoriteGenres: Value(favoriteGenres),
      backendUrl: Value(backendUrl),
      speedMultiplier: Value(speedMultiplier),
      userId: Value(userId),
    );
  }

  factory SettingRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return SettingRow(
      id: serializer.fromJson<int>(json['id']),
      favoriteGenres: serializer.fromJson<String>(json['favoriteGenres']),
      backendUrl: serializer.fromJson<String>(json['backendUrl']),
      speedMultiplier: serializer.fromJson<int>(json['speedMultiplier']),
      userId: serializer.fromJson<String>(json['userId']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'favoriteGenres': serializer.toJson<String>(favoriteGenres),
      'backendUrl': serializer.toJson<String>(backendUrl),
      'speedMultiplier': serializer.toJson<int>(speedMultiplier),
      'userId': serializer.toJson<String>(userId),
    };
  }

  SettingRow copyWith({
    int? id,
    String? favoriteGenres,
    String? backendUrl,
    int? speedMultiplier,
    String? userId,
  }) => SettingRow(
    id: id ?? this.id,
    favoriteGenres: favoriteGenres ?? this.favoriteGenres,
    backendUrl: backendUrl ?? this.backendUrl,
    speedMultiplier: speedMultiplier ?? this.speedMultiplier,
    userId: userId ?? this.userId,
  );
  SettingRow copyWithCompanion(SettingsCompanion data) {
    return SettingRow(
      id: data.id.present ? data.id.value : this.id,
      favoriteGenres: data.favoriteGenres.present
          ? data.favoriteGenres.value
          : this.favoriteGenres,
      backendUrl: data.backendUrl.present
          ? data.backendUrl.value
          : this.backendUrl,
      speedMultiplier: data.speedMultiplier.present
          ? data.speedMultiplier.value
          : this.speedMultiplier,
      userId: data.userId.present ? data.userId.value : this.userId,
    );
  }

  @override
  String toString() {
    return (StringBuffer('SettingRow(')
          ..write('id: $id, ')
          ..write('favoriteGenres: $favoriteGenres, ')
          ..write('backendUrl: $backendUrl, ')
          ..write('speedMultiplier: $speedMultiplier, ')
          ..write('userId: $userId')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(id, favoriteGenres, backendUrl, speedMultiplier, userId);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SettingRow &&
          other.id == this.id &&
          other.favoriteGenres == this.favoriteGenres &&
          other.backendUrl == this.backendUrl &&
          other.speedMultiplier == this.speedMultiplier &&
          other.userId == this.userId);
}

class SettingsCompanion extends UpdateCompanion<SettingRow> {
  final Value<int> id;
  final Value<String> favoriteGenres;
  final Value<String> backendUrl;
  final Value<int> speedMultiplier;
  final Value<String> userId;
  const SettingsCompanion({
    this.id = const Value.absent(),
    this.favoriteGenres = const Value.absent(),
    this.backendUrl = const Value.absent(),
    this.speedMultiplier = const Value.absent(),
    this.userId = const Value.absent(),
  });
  SettingsCompanion.insert({
    this.id = const Value.absent(),
    required String favoriteGenres,
    required String backendUrl,
    this.speedMultiplier = const Value.absent(),
    required String userId,
  }) : favoriteGenres = Value(favoriteGenres),
       backendUrl = Value(backendUrl),
       userId = Value(userId);
  static Insertable<SettingRow> custom({
    Expression<int>? id,
    Expression<String>? favoriteGenres,
    Expression<String>? backendUrl,
    Expression<int>? speedMultiplier,
    Expression<String>? userId,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (favoriteGenres != null) 'favorite_genres': favoriteGenres,
      if (backendUrl != null) 'backend_url': backendUrl,
      if (speedMultiplier != null) 'speed_multiplier': speedMultiplier,
      if (userId != null) 'user_id': userId,
    });
  }

  SettingsCompanion copyWith({
    Value<int>? id,
    Value<String>? favoriteGenres,
    Value<String>? backendUrl,
    Value<int>? speedMultiplier,
    Value<String>? userId,
  }) {
    return SettingsCompanion(
      id: id ?? this.id,
      favoriteGenres: favoriteGenres ?? this.favoriteGenres,
      backendUrl: backendUrl ?? this.backendUrl,
      speedMultiplier: speedMultiplier ?? this.speedMultiplier,
      userId: userId ?? this.userId,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (favoriteGenres.present) {
      map['favorite_genres'] = Variable<String>(favoriteGenres.value);
    }
    if (backendUrl.present) {
      map['backend_url'] = Variable<String>(backendUrl.value);
    }
    if (speedMultiplier.present) {
      map['speed_multiplier'] = Variable<int>(speedMultiplier.value);
    }
    if (userId.present) {
      map['user_id'] = Variable<String>(userId.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('SettingsCompanion(')
          ..write('id: $id, ')
          ..write('favoriteGenres: $favoriteGenres, ')
          ..write('backendUrl: $backendUrl, ')
          ..write('speedMultiplier: $speedMultiplier, ')
          ..write('userId: $userId')
          ..write(')'))
        .toString();
  }
}

class $CachedRecommendationsTable extends CachedRecommendations
    with TableInfo<$CachedRecommendationsTable, CachedRecommendationRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $CachedRecommendationsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    hasAutoIncrement: true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'PRIMARY KEY AUTOINCREMENT',
    ),
  );
  static const VerificationMeta _trackIdMeta = const VerificationMeta(
    'trackId',
  );
  @override
  late final GeneratedColumn<String> trackId = GeneratedColumn<String>(
    'track_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _trackNameMeta = const VerificationMeta(
    'trackName',
  );
  @override
  late final GeneratedColumn<String> trackName = GeneratedColumn<String>(
    'track_name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _trackArtistMeta = const VerificationMeta(
    'trackArtist',
  );
  @override
  late final GeneratedColumn<String> trackArtist = GeneratedColumn<String>(
    'track_artist',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _playlistGenreMeta = const VerificationMeta(
    'playlistGenre',
  );
  @override
  late final GeneratedColumn<String> playlistGenre = GeneratedColumn<String>(
    'playlist_genre',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _scoreMeta = const VerificationMeta('score');
  @override
  late final GeneratedColumn<double> score = GeneratedColumn<double>(
    'score',
    aliasedName,
    false,
    type: DriftSqlType.double,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _exploreMeta = const VerificationMeta(
    'explore',
  );
  @override
  late final GeneratedColumn<bool> explore = GeneratedColumn<bool>(
    'explore',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("explore" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _positionMeta = const VerificationMeta(
    'position',
  );
  @override
  late final GeneratedColumn<int> position = GeneratedColumn<int>(
    'position',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _fetchedAtMeta = const VerificationMeta(
    'fetchedAt',
  );
  @override
  late final GeneratedColumn<String> fetchedAt = GeneratedColumn<String>(
    'fetched_at',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _modelVersionMeta = const VerificationMeta(
    'modelVersion',
  );
  @override
  late final GeneratedColumn<String> modelVersion = GeneratedColumn<String>(
    'model_version',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    trackId,
    trackName,
    trackArtist,
    playlistGenre,
    score,
    explore,
    position,
    fetchedAt,
    modelVersion,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'cached_recommendations';
  @override
  VerificationContext validateIntegrity(
    Insertable<CachedRecommendationRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('track_id')) {
      context.handle(
        _trackIdMeta,
        trackId.isAcceptableOrUnknown(data['track_id']!, _trackIdMeta),
      );
    } else if (isInserting) {
      context.missing(_trackIdMeta);
    }
    if (data.containsKey('track_name')) {
      context.handle(
        _trackNameMeta,
        trackName.isAcceptableOrUnknown(data['track_name']!, _trackNameMeta),
      );
    } else if (isInserting) {
      context.missing(_trackNameMeta);
    }
    if (data.containsKey('track_artist')) {
      context.handle(
        _trackArtistMeta,
        trackArtist.isAcceptableOrUnknown(
          data['track_artist']!,
          _trackArtistMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_trackArtistMeta);
    }
    if (data.containsKey('playlist_genre')) {
      context.handle(
        _playlistGenreMeta,
        playlistGenre.isAcceptableOrUnknown(
          data['playlist_genre']!,
          _playlistGenreMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_playlistGenreMeta);
    }
    if (data.containsKey('score')) {
      context.handle(
        _scoreMeta,
        score.isAcceptableOrUnknown(data['score']!, _scoreMeta),
      );
    } else if (isInserting) {
      context.missing(_scoreMeta);
    }
    if (data.containsKey('explore')) {
      context.handle(
        _exploreMeta,
        explore.isAcceptableOrUnknown(data['explore']!, _exploreMeta),
      );
    }
    if (data.containsKey('position')) {
      context.handle(
        _positionMeta,
        position.isAcceptableOrUnknown(data['position']!, _positionMeta),
      );
    } else if (isInserting) {
      context.missing(_positionMeta);
    }
    if (data.containsKey('fetched_at')) {
      context.handle(
        _fetchedAtMeta,
        fetchedAt.isAcceptableOrUnknown(data['fetched_at']!, _fetchedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_fetchedAtMeta);
    }
    if (data.containsKey('model_version')) {
      context.handle(
        _modelVersionMeta,
        modelVersion.isAcceptableOrUnknown(
          data['model_version']!,
          _modelVersionMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_modelVersionMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  CachedRecommendationRow map(
    Map<String, dynamic> data, {
    String? tablePrefix,
  }) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return CachedRecommendationRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      trackId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}track_id'],
      )!,
      trackName: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}track_name'],
      )!,
      trackArtist: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}track_artist'],
      )!,
      playlistGenre: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}playlist_genre'],
      )!,
      score: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}score'],
      )!,
      explore: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}explore'],
      )!,
      position: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}position'],
      )!,
      fetchedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}fetched_at'],
      )!,
      modelVersion: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}model_version'],
      )!,
    );
  }

  @override
  $CachedRecommendationsTable createAlias(String alias) {
    return $CachedRecommendationsTable(attachedDatabase, alias);
  }
}

class CachedRecommendationRow extends DataClass
    implements Insertable<CachedRecommendationRow> {
  final int id;
  final String trackId;
  final String trackName;
  final String trackArtist;
  final String playlistGenre;
  final double score;
  final bool explore;
  final int position;
  final String fetchedAt;
  final String modelVersion;
  const CachedRecommendationRow({
    required this.id,
    required this.trackId,
    required this.trackName,
    required this.trackArtist,
    required this.playlistGenre,
    required this.score,
    required this.explore,
    required this.position,
    required this.fetchedAt,
    required this.modelVersion,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['track_id'] = Variable<String>(trackId);
    map['track_name'] = Variable<String>(trackName);
    map['track_artist'] = Variable<String>(trackArtist);
    map['playlist_genre'] = Variable<String>(playlistGenre);
    map['score'] = Variable<double>(score);
    map['explore'] = Variable<bool>(explore);
    map['position'] = Variable<int>(position);
    map['fetched_at'] = Variable<String>(fetchedAt);
    map['model_version'] = Variable<String>(modelVersion);
    return map;
  }

  CachedRecommendationsCompanion toCompanion(bool nullToAbsent) {
    return CachedRecommendationsCompanion(
      id: Value(id),
      trackId: Value(trackId),
      trackName: Value(trackName),
      trackArtist: Value(trackArtist),
      playlistGenre: Value(playlistGenre),
      score: Value(score),
      explore: Value(explore),
      position: Value(position),
      fetchedAt: Value(fetchedAt),
      modelVersion: Value(modelVersion),
    );
  }

  factory CachedRecommendationRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return CachedRecommendationRow(
      id: serializer.fromJson<int>(json['id']),
      trackId: serializer.fromJson<String>(json['trackId']),
      trackName: serializer.fromJson<String>(json['trackName']),
      trackArtist: serializer.fromJson<String>(json['trackArtist']),
      playlistGenre: serializer.fromJson<String>(json['playlistGenre']),
      score: serializer.fromJson<double>(json['score']),
      explore: serializer.fromJson<bool>(json['explore']),
      position: serializer.fromJson<int>(json['position']),
      fetchedAt: serializer.fromJson<String>(json['fetchedAt']),
      modelVersion: serializer.fromJson<String>(json['modelVersion']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'trackId': serializer.toJson<String>(trackId),
      'trackName': serializer.toJson<String>(trackName),
      'trackArtist': serializer.toJson<String>(trackArtist),
      'playlistGenre': serializer.toJson<String>(playlistGenre),
      'score': serializer.toJson<double>(score),
      'explore': serializer.toJson<bool>(explore),
      'position': serializer.toJson<int>(position),
      'fetchedAt': serializer.toJson<String>(fetchedAt),
      'modelVersion': serializer.toJson<String>(modelVersion),
    };
  }

  CachedRecommendationRow copyWith({
    int? id,
    String? trackId,
    String? trackName,
    String? trackArtist,
    String? playlistGenre,
    double? score,
    bool? explore,
    int? position,
    String? fetchedAt,
    String? modelVersion,
  }) => CachedRecommendationRow(
    id: id ?? this.id,
    trackId: trackId ?? this.trackId,
    trackName: trackName ?? this.trackName,
    trackArtist: trackArtist ?? this.trackArtist,
    playlistGenre: playlistGenre ?? this.playlistGenre,
    score: score ?? this.score,
    explore: explore ?? this.explore,
    position: position ?? this.position,
    fetchedAt: fetchedAt ?? this.fetchedAt,
    modelVersion: modelVersion ?? this.modelVersion,
  );
  CachedRecommendationRow copyWithCompanion(
    CachedRecommendationsCompanion data,
  ) {
    return CachedRecommendationRow(
      id: data.id.present ? data.id.value : this.id,
      trackId: data.trackId.present ? data.trackId.value : this.trackId,
      trackName: data.trackName.present ? data.trackName.value : this.trackName,
      trackArtist: data.trackArtist.present
          ? data.trackArtist.value
          : this.trackArtist,
      playlistGenre: data.playlistGenre.present
          ? data.playlistGenre.value
          : this.playlistGenre,
      score: data.score.present ? data.score.value : this.score,
      explore: data.explore.present ? data.explore.value : this.explore,
      position: data.position.present ? data.position.value : this.position,
      fetchedAt: data.fetchedAt.present ? data.fetchedAt.value : this.fetchedAt,
      modelVersion: data.modelVersion.present
          ? data.modelVersion.value
          : this.modelVersion,
    );
  }

  @override
  String toString() {
    return (StringBuffer('CachedRecommendationRow(')
          ..write('id: $id, ')
          ..write('trackId: $trackId, ')
          ..write('trackName: $trackName, ')
          ..write('trackArtist: $trackArtist, ')
          ..write('playlistGenre: $playlistGenre, ')
          ..write('score: $score, ')
          ..write('explore: $explore, ')
          ..write('position: $position, ')
          ..write('fetchedAt: $fetchedAt, ')
          ..write('modelVersion: $modelVersion')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    trackId,
    trackName,
    trackArtist,
    playlistGenre,
    score,
    explore,
    position,
    fetchedAt,
    modelVersion,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is CachedRecommendationRow &&
          other.id == this.id &&
          other.trackId == this.trackId &&
          other.trackName == this.trackName &&
          other.trackArtist == this.trackArtist &&
          other.playlistGenre == this.playlistGenre &&
          other.score == this.score &&
          other.explore == this.explore &&
          other.position == this.position &&
          other.fetchedAt == this.fetchedAt &&
          other.modelVersion == this.modelVersion);
}

class CachedRecommendationsCompanion
    extends UpdateCompanion<CachedRecommendationRow> {
  final Value<int> id;
  final Value<String> trackId;
  final Value<String> trackName;
  final Value<String> trackArtist;
  final Value<String> playlistGenre;
  final Value<double> score;
  final Value<bool> explore;
  final Value<int> position;
  final Value<String> fetchedAt;
  final Value<String> modelVersion;
  const CachedRecommendationsCompanion({
    this.id = const Value.absent(),
    this.trackId = const Value.absent(),
    this.trackName = const Value.absent(),
    this.trackArtist = const Value.absent(),
    this.playlistGenre = const Value.absent(),
    this.score = const Value.absent(),
    this.explore = const Value.absent(),
    this.position = const Value.absent(),
    this.fetchedAt = const Value.absent(),
    this.modelVersion = const Value.absent(),
  });
  CachedRecommendationsCompanion.insert({
    this.id = const Value.absent(),
    required String trackId,
    required String trackName,
    required String trackArtist,
    required String playlistGenre,
    required double score,
    this.explore = const Value.absent(),
    required int position,
    required String fetchedAt,
    required String modelVersion,
  }) : trackId = Value(trackId),
       trackName = Value(trackName),
       trackArtist = Value(trackArtist),
       playlistGenre = Value(playlistGenre),
       score = Value(score),
       position = Value(position),
       fetchedAt = Value(fetchedAt),
       modelVersion = Value(modelVersion);
  static Insertable<CachedRecommendationRow> custom({
    Expression<int>? id,
    Expression<String>? trackId,
    Expression<String>? trackName,
    Expression<String>? trackArtist,
    Expression<String>? playlistGenre,
    Expression<double>? score,
    Expression<bool>? explore,
    Expression<int>? position,
    Expression<String>? fetchedAt,
    Expression<String>? modelVersion,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (trackId != null) 'track_id': trackId,
      if (trackName != null) 'track_name': trackName,
      if (trackArtist != null) 'track_artist': trackArtist,
      if (playlistGenre != null) 'playlist_genre': playlistGenre,
      if (score != null) 'score': score,
      if (explore != null) 'explore': explore,
      if (position != null) 'position': position,
      if (fetchedAt != null) 'fetched_at': fetchedAt,
      if (modelVersion != null) 'model_version': modelVersion,
    });
  }

  CachedRecommendationsCompanion copyWith({
    Value<int>? id,
    Value<String>? trackId,
    Value<String>? trackName,
    Value<String>? trackArtist,
    Value<String>? playlistGenre,
    Value<double>? score,
    Value<bool>? explore,
    Value<int>? position,
    Value<String>? fetchedAt,
    Value<String>? modelVersion,
  }) {
    return CachedRecommendationsCompanion(
      id: id ?? this.id,
      trackId: trackId ?? this.trackId,
      trackName: trackName ?? this.trackName,
      trackArtist: trackArtist ?? this.trackArtist,
      playlistGenre: playlistGenre ?? this.playlistGenre,
      score: score ?? this.score,
      explore: explore ?? this.explore,
      position: position ?? this.position,
      fetchedAt: fetchedAt ?? this.fetchedAt,
      modelVersion: modelVersion ?? this.modelVersion,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (trackId.present) {
      map['track_id'] = Variable<String>(trackId.value);
    }
    if (trackName.present) {
      map['track_name'] = Variable<String>(trackName.value);
    }
    if (trackArtist.present) {
      map['track_artist'] = Variable<String>(trackArtist.value);
    }
    if (playlistGenre.present) {
      map['playlist_genre'] = Variable<String>(playlistGenre.value);
    }
    if (score.present) {
      map['score'] = Variable<double>(score.value);
    }
    if (explore.present) {
      map['explore'] = Variable<bool>(explore.value);
    }
    if (position.present) {
      map['position'] = Variable<int>(position.value);
    }
    if (fetchedAt.present) {
      map['fetched_at'] = Variable<String>(fetchedAt.value);
    }
    if (modelVersion.present) {
      map['model_version'] = Variable<String>(modelVersion.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('CachedRecommendationsCompanion(')
          ..write('id: $id, ')
          ..write('trackId: $trackId, ')
          ..write('trackName: $trackName, ')
          ..write('trackArtist: $trackArtist, ')
          ..write('playlistGenre: $playlistGenre, ')
          ..write('score: $score, ')
          ..write('explore: $explore, ')
          ..write('position: $position, ')
          ..write('fetchedAt: $fetchedAt, ')
          ..write('modelVersion: $modelVersion')
          ..write(')'))
        .toString();
  }
}

abstract class _$AppDatabase extends GeneratedDatabase {
  _$AppDatabase(QueryExecutor e) : super(e);
  $AppDatabaseManager get managers => $AppDatabaseManager(this);
  late final $ListenEventsTable listenEvents = $ListenEventsTable(this);
  late final $LikedTracksTable likedTracks = $LikedTracksTable(this);
  late final $SettingsTable settings = $SettingsTable(this);
  late final $CachedRecommendationsTable cachedRecommendations =
      $CachedRecommendationsTable(this);
  @override
  Iterable<TableInfo<Table, Object?>> get allTables =>
      allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => [
    listenEvents,
    likedTracks,
    settings,
    cachedRecommendations,
  ];
}

typedef $$ListenEventsTableCreateCompanionBuilder =
    ListenEventsCompanion Function({
      required String eventId,
      required String userId,
      required String trackId,
      required String startedAt,
      required int listenedMs,
      required int durationMs,
      required double completionRatio,
      required String action,
      required String source,
      required String sessionId,
      Value<int> rowid,
    });
typedef $$ListenEventsTableUpdateCompanionBuilder =
    ListenEventsCompanion Function({
      Value<String> eventId,
      Value<String> userId,
      Value<String> trackId,
      Value<String> startedAt,
      Value<int> listenedMs,
      Value<int> durationMs,
      Value<double> completionRatio,
      Value<String> action,
      Value<String> source,
      Value<String> sessionId,
      Value<int> rowid,
    });

class $$ListenEventsTableFilterComposer
    extends Composer<_$AppDatabase, $ListenEventsTable> {
  $$ListenEventsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get eventId => $composableBuilder(
    column: $table.eventId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get userId => $composableBuilder(
    column: $table.userId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get trackId => $composableBuilder(
    column: $table.trackId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get startedAt => $composableBuilder(
    column: $table.startedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get listenedMs => $composableBuilder(
    column: $table.listenedMs,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get durationMs => $composableBuilder(
    column: $table.durationMs,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get completionRatio => $composableBuilder(
    column: $table.completionRatio,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get action => $composableBuilder(
    column: $table.action,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get source => $composableBuilder(
    column: $table.source,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get sessionId => $composableBuilder(
    column: $table.sessionId,
    builder: (column) => ColumnFilters(column),
  );
}

class $$ListenEventsTableOrderingComposer
    extends Composer<_$AppDatabase, $ListenEventsTable> {
  $$ListenEventsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get eventId => $composableBuilder(
    column: $table.eventId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get userId => $composableBuilder(
    column: $table.userId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get trackId => $composableBuilder(
    column: $table.trackId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get startedAt => $composableBuilder(
    column: $table.startedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get listenedMs => $composableBuilder(
    column: $table.listenedMs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get durationMs => $composableBuilder(
    column: $table.durationMs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get completionRatio => $composableBuilder(
    column: $table.completionRatio,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get action => $composableBuilder(
    column: $table.action,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get source => $composableBuilder(
    column: $table.source,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get sessionId => $composableBuilder(
    column: $table.sessionId,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$ListenEventsTableAnnotationComposer
    extends Composer<_$AppDatabase, $ListenEventsTable> {
  $$ListenEventsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get eventId =>
      $composableBuilder(column: $table.eventId, builder: (column) => column);

  GeneratedColumn<String> get userId =>
      $composableBuilder(column: $table.userId, builder: (column) => column);

  GeneratedColumn<String> get trackId =>
      $composableBuilder(column: $table.trackId, builder: (column) => column);

  GeneratedColumn<String> get startedAt =>
      $composableBuilder(column: $table.startedAt, builder: (column) => column);

  GeneratedColumn<int> get listenedMs => $composableBuilder(
    column: $table.listenedMs,
    builder: (column) => column,
  );

  GeneratedColumn<int> get durationMs => $composableBuilder(
    column: $table.durationMs,
    builder: (column) => column,
  );

  GeneratedColumn<double> get completionRatio => $composableBuilder(
    column: $table.completionRatio,
    builder: (column) => column,
  );

  GeneratedColumn<String> get action =>
      $composableBuilder(column: $table.action, builder: (column) => column);

  GeneratedColumn<String> get source =>
      $composableBuilder(column: $table.source, builder: (column) => column);

  GeneratedColumn<String> get sessionId =>
      $composableBuilder(column: $table.sessionId, builder: (column) => column);
}

class $$ListenEventsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $ListenEventsTable,
          ListenEvent,
          $$ListenEventsTableFilterComposer,
          $$ListenEventsTableOrderingComposer,
          $$ListenEventsTableAnnotationComposer,
          $$ListenEventsTableCreateCompanionBuilder,
          $$ListenEventsTableUpdateCompanionBuilder,
          (
            ListenEvent,
            BaseReferences<_$AppDatabase, $ListenEventsTable, ListenEvent>,
          ),
          ListenEvent,
          PrefetchHooks Function()
        > {
  $$ListenEventsTableTableManager(_$AppDatabase db, $ListenEventsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$ListenEventsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$ListenEventsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$ListenEventsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> eventId = const Value.absent(),
                Value<String> userId = const Value.absent(),
                Value<String> trackId = const Value.absent(),
                Value<String> startedAt = const Value.absent(),
                Value<int> listenedMs = const Value.absent(),
                Value<int> durationMs = const Value.absent(),
                Value<double> completionRatio = const Value.absent(),
                Value<String> action = const Value.absent(),
                Value<String> source = const Value.absent(),
                Value<String> sessionId = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ListenEventsCompanion(
                eventId: eventId,
                userId: userId,
                trackId: trackId,
                startedAt: startedAt,
                listenedMs: listenedMs,
                durationMs: durationMs,
                completionRatio: completionRatio,
                action: action,
                source: source,
                sessionId: sessionId,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String eventId,
                required String userId,
                required String trackId,
                required String startedAt,
                required int listenedMs,
                required int durationMs,
                required double completionRatio,
                required String action,
                required String source,
                required String sessionId,
                Value<int> rowid = const Value.absent(),
              }) => ListenEventsCompanion.insert(
                eventId: eventId,
                userId: userId,
                trackId: trackId,
                startedAt: startedAt,
                listenedMs: listenedMs,
                durationMs: durationMs,
                completionRatio: completionRatio,
                action: action,
                source: source,
                sessionId: sessionId,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$ListenEventsTable, ListenEvent>(table),
                  BaseReferences<
                    _$AppDatabase,
                    $ListenEventsTable,
                    ListenEvent
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$ListenEventsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $ListenEventsTable,
      ListenEvent,
      $$ListenEventsTableFilterComposer,
      $$ListenEventsTableOrderingComposer,
      $$ListenEventsTableAnnotationComposer,
      $$ListenEventsTableCreateCompanionBuilder,
      $$ListenEventsTableUpdateCompanionBuilder,
      (
        ListenEvent,
        BaseReferences<_$AppDatabase, $ListenEventsTable, ListenEvent>,
      ),
      ListenEvent,
      PrefetchHooks Function()
    >;
typedef $$LikedTracksTableCreateCompanionBuilder =
    LikedTracksCompanion Function({
      required String trackId,
      required String trackName,
      required String trackArtist,
      required String playlistGenre,
      required int durationMs,
      required String likedAt,
      Value<int> rowid,
    });
typedef $$LikedTracksTableUpdateCompanionBuilder =
    LikedTracksCompanion Function({
      Value<String> trackId,
      Value<String> trackName,
      Value<String> trackArtist,
      Value<String> playlistGenre,
      Value<int> durationMs,
      Value<String> likedAt,
      Value<int> rowid,
    });

class $$LikedTracksTableFilterComposer
    extends Composer<_$AppDatabase, $LikedTracksTable> {
  $$LikedTracksTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get trackId => $composableBuilder(
    column: $table.trackId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get trackName => $composableBuilder(
    column: $table.trackName,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get trackArtist => $composableBuilder(
    column: $table.trackArtist,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get playlistGenre => $composableBuilder(
    column: $table.playlistGenre,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get durationMs => $composableBuilder(
    column: $table.durationMs,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get likedAt => $composableBuilder(
    column: $table.likedAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$LikedTracksTableOrderingComposer
    extends Composer<_$AppDatabase, $LikedTracksTable> {
  $$LikedTracksTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get trackId => $composableBuilder(
    column: $table.trackId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get trackName => $composableBuilder(
    column: $table.trackName,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get trackArtist => $composableBuilder(
    column: $table.trackArtist,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get playlistGenre => $composableBuilder(
    column: $table.playlistGenre,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get durationMs => $composableBuilder(
    column: $table.durationMs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get likedAt => $composableBuilder(
    column: $table.likedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$LikedTracksTableAnnotationComposer
    extends Composer<_$AppDatabase, $LikedTracksTable> {
  $$LikedTracksTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get trackId =>
      $composableBuilder(column: $table.trackId, builder: (column) => column);

  GeneratedColumn<String> get trackName =>
      $composableBuilder(column: $table.trackName, builder: (column) => column);

  GeneratedColumn<String> get trackArtist => $composableBuilder(
    column: $table.trackArtist,
    builder: (column) => column,
  );

  GeneratedColumn<String> get playlistGenre => $composableBuilder(
    column: $table.playlistGenre,
    builder: (column) => column,
  );

  GeneratedColumn<int> get durationMs => $composableBuilder(
    column: $table.durationMs,
    builder: (column) => column,
  );

  GeneratedColumn<String> get likedAt =>
      $composableBuilder(column: $table.likedAt, builder: (column) => column);
}

class $$LikedTracksTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $LikedTracksTable,
          LikedTrack,
          $$LikedTracksTableFilterComposer,
          $$LikedTracksTableOrderingComposer,
          $$LikedTracksTableAnnotationComposer,
          $$LikedTracksTableCreateCompanionBuilder,
          $$LikedTracksTableUpdateCompanionBuilder,
          (
            LikedTrack,
            BaseReferences<_$AppDatabase, $LikedTracksTable, LikedTrack>,
          ),
          LikedTrack,
          PrefetchHooks Function()
        > {
  $$LikedTracksTableTableManager(_$AppDatabase db, $LikedTracksTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$LikedTracksTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$LikedTracksTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$LikedTracksTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> trackId = const Value.absent(),
                Value<String> trackName = const Value.absent(),
                Value<String> trackArtist = const Value.absent(),
                Value<String> playlistGenre = const Value.absent(),
                Value<int> durationMs = const Value.absent(),
                Value<String> likedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => LikedTracksCompanion(
                trackId: trackId,
                trackName: trackName,
                trackArtist: trackArtist,
                playlistGenre: playlistGenre,
                durationMs: durationMs,
                likedAt: likedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String trackId,
                required String trackName,
                required String trackArtist,
                required String playlistGenre,
                required int durationMs,
                required String likedAt,
                Value<int> rowid = const Value.absent(),
              }) => LikedTracksCompanion.insert(
                trackId: trackId,
                trackName: trackName,
                trackArtist: trackArtist,
                playlistGenre: playlistGenre,
                durationMs: durationMs,
                likedAt: likedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$LikedTracksTable, LikedTrack>(table),
                  BaseReferences<_$AppDatabase, $LikedTracksTable, LikedTrack>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$LikedTracksTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $LikedTracksTable,
      LikedTrack,
      $$LikedTracksTableFilterComposer,
      $$LikedTracksTableOrderingComposer,
      $$LikedTracksTableAnnotationComposer,
      $$LikedTracksTableCreateCompanionBuilder,
      $$LikedTracksTableUpdateCompanionBuilder,
      (
        LikedTrack,
        BaseReferences<_$AppDatabase, $LikedTracksTable, LikedTrack>,
      ),
      LikedTrack,
      PrefetchHooks Function()
    >;
typedef $$SettingsTableCreateCompanionBuilder = SettingsCompanion Function({
  Value<int> id,
  required String favoriteGenres,
  required String backendUrl,
  Value<int> speedMultiplier,
  required String userId,
});
typedef $$SettingsTableUpdateCompanionBuilder = SettingsCompanion Function({
  Value<int> id,
  Value<String> favoriteGenres,
  Value<String> backendUrl,
  Value<int> speedMultiplier,
  Value<String> userId,
});

class $$SettingsTableFilterComposer
    extends Composer<_$AppDatabase, $SettingsTable> {
  $$SettingsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get favoriteGenres => $composableBuilder(
    column: $table.favoriteGenres,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get backendUrl => $composableBuilder(
    column: $table.backendUrl,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get speedMultiplier => $composableBuilder(
    column: $table.speedMultiplier,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get userId => $composableBuilder(
    column: $table.userId,
    builder: (column) => ColumnFilters(column),
  );
}

class $$SettingsTableOrderingComposer
    extends Composer<_$AppDatabase, $SettingsTable> {
  $$SettingsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get favoriteGenres => $composableBuilder(
    column: $table.favoriteGenres,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get backendUrl => $composableBuilder(
    column: $table.backendUrl,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get speedMultiplier => $composableBuilder(
    column: $table.speedMultiplier,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get userId => $composableBuilder(
    column: $table.userId,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$SettingsTableAnnotationComposer
    extends Composer<_$AppDatabase, $SettingsTable> {
  $$SettingsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get favoriteGenres => $composableBuilder(
    column: $table.favoriteGenres,
    builder: (column) => column,
  );

  GeneratedColumn<String> get backendUrl => $composableBuilder(
    column: $table.backendUrl,
    builder: (column) => column,
  );

  GeneratedColumn<int> get speedMultiplier => $composableBuilder(
    column: $table.speedMultiplier,
    builder: (column) => column,
  );

  GeneratedColumn<String> get userId =>
      $composableBuilder(column: $table.userId, builder: (column) => column);
}

class $$SettingsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $SettingsTable,
          SettingRow,
          $$SettingsTableFilterComposer,
          $$SettingsTableOrderingComposer,
          $$SettingsTableAnnotationComposer,
          $$SettingsTableCreateCompanionBuilder,
          $$SettingsTableUpdateCompanionBuilder,
          (
            SettingRow,
            BaseReferences<_$AppDatabase, $SettingsTable, SettingRow>,
          ),
          SettingRow,
          PrefetchHooks Function()
        > {
  $$SettingsTableTableManager(_$AppDatabase db, $SettingsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$SettingsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$SettingsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$SettingsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<String> favoriteGenres = const Value.absent(),
                Value<String> backendUrl = const Value.absent(),
                Value<int> speedMultiplier = const Value.absent(),
                Value<String> userId = const Value.absent(),
              }) => SettingsCompanion(
                id: id,
                favoriteGenres: favoriteGenres,
                backendUrl: backendUrl,
                speedMultiplier: speedMultiplier,
                userId: userId,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required String favoriteGenres,
                required String backendUrl,
                Value<int> speedMultiplier = const Value.absent(),
                required String userId,
              }) => SettingsCompanion.insert(
                id: id,
                favoriteGenres: favoriteGenres,
                backendUrl: backendUrl,
                speedMultiplier: speedMultiplier,
                userId: userId,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$SettingsTable, SettingRow>(table),
                  BaseReferences<_$AppDatabase, $SettingsTable, SettingRow>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$SettingsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $SettingsTable,
      SettingRow,
      $$SettingsTableFilterComposer,
      $$SettingsTableOrderingComposer,
      $$SettingsTableAnnotationComposer,
      $$SettingsTableCreateCompanionBuilder,
      $$SettingsTableUpdateCompanionBuilder,
      (SettingRow, BaseReferences<_$AppDatabase, $SettingsTable, SettingRow>),
      SettingRow,
      PrefetchHooks Function()
    >;
typedef $$CachedRecommendationsTableCreateCompanionBuilder =
    CachedRecommendationsCompanion Function({
      Value<int> id,
      required String trackId,
      required String trackName,
      required String trackArtist,
      required String playlistGenre,
      required double score,
      Value<bool> explore,
      required int position,
      required String fetchedAt,
      required String modelVersion,
    });
typedef $$CachedRecommendationsTableUpdateCompanionBuilder =
    CachedRecommendationsCompanion Function({
      Value<int> id,
      Value<String> trackId,
      Value<String> trackName,
      Value<String> trackArtist,
      Value<String> playlistGenre,
      Value<double> score,
      Value<bool> explore,
      Value<int> position,
      Value<String> fetchedAt,
      Value<String> modelVersion,
    });

class $$CachedRecommendationsTableFilterComposer
    extends Composer<_$AppDatabase, $CachedRecommendationsTable> {
  $$CachedRecommendationsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get trackId => $composableBuilder(
    column: $table.trackId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get trackName => $composableBuilder(
    column: $table.trackName,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get trackArtist => $composableBuilder(
    column: $table.trackArtist,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get playlistGenre => $composableBuilder(
    column: $table.playlistGenre,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get score => $composableBuilder(
    column: $table.score,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get explore => $composableBuilder(
    column: $table.explore,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get position => $composableBuilder(
    column: $table.position,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get fetchedAt => $composableBuilder(
    column: $table.fetchedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get modelVersion => $composableBuilder(
    column: $table.modelVersion,
    builder: (column) => ColumnFilters(column),
  );
}

class $$CachedRecommendationsTableOrderingComposer
    extends Composer<_$AppDatabase, $CachedRecommendationsTable> {
  $$CachedRecommendationsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get trackId => $composableBuilder(
    column: $table.trackId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get trackName => $composableBuilder(
    column: $table.trackName,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get trackArtist => $composableBuilder(
    column: $table.trackArtist,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get playlistGenre => $composableBuilder(
    column: $table.playlistGenre,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get score => $composableBuilder(
    column: $table.score,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get explore => $composableBuilder(
    column: $table.explore,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get position => $composableBuilder(
    column: $table.position,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get fetchedAt => $composableBuilder(
    column: $table.fetchedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get modelVersion => $composableBuilder(
    column: $table.modelVersion,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$CachedRecommendationsTableAnnotationComposer
    extends Composer<_$AppDatabase, $CachedRecommendationsTable> {
  $$CachedRecommendationsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get trackId =>
      $composableBuilder(column: $table.trackId, builder: (column) => column);

  GeneratedColumn<String> get trackName =>
      $composableBuilder(column: $table.trackName, builder: (column) => column);

  GeneratedColumn<String> get trackArtist => $composableBuilder(
    column: $table.trackArtist,
    builder: (column) => column,
  );

  GeneratedColumn<String> get playlistGenre => $composableBuilder(
    column: $table.playlistGenre,
    builder: (column) => column,
  );

  GeneratedColumn<double> get score =>
      $composableBuilder(column: $table.score, builder: (column) => column);

  GeneratedColumn<bool> get explore =>
      $composableBuilder(column: $table.explore, builder: (column) => column);

  GeneratedColumn<int> get position =>
      $composableBuilder(column: $table.position, builder: (column) => column);

  GeneratedColumn<String> get fetchedAt =>
      $composableBuilder(column: $table.fetchedAt, builder: (column) => column);

  GeneratedColumn<String> get modelVersion => $composableBuilder(
    column: $table.modelVersion,
    builder: (column) => column,
  );
}

class $$CachedRecommendationsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $CachedRecommendationsTable,
          CachedRecommendationRow,
          $$CachedRecommendationsTableFilterComposer,
          $$CachedRecommendationsTableOrderingComposer,
          $$CachedRecommendationsTableAnnotationComposer,
          $$CachedRecommendationsTableCreateCompanionBuilder,
          $$CachedRecommendationsTableUpdateCompanionBuilder,
          (
            CachedRecommendationRow,
            BaseReferences<
              _$AppDatabase,
              $CachedRecommendationsTable,
              CachedRecommendationRow
            >,
          ),
          CachedRecommendationRow,
          PrefetchHooks Function()
        > {
  $$CachedRecommendationsTableTableManager(
    _$AppDatabase db,
    $CachedRecommendationsTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$CachedRecommendationsTableFilterComposer(
                $db: db,
                $table: table,
              ),
          createOrderingComposer: () =>
              $$CachedRecommendationsTableOrderingComposer(
                $db: db,
                $table: table,
              ),
          createComputedFieldComposer: () =>
              $$CachedRecommendationsTableAnnotationComposer(
                $db: db,
                $table: table,
              ),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<String> trackId = const Value.absent(),
                Value<String> trackName = const Value.absent(),
                Value<String> trackArtist = const Value.absent(),
                Value<String> playlistGenre = const Value.absent(),
                Value<double> score = const Value.absent(),
                Value<bool> explore = const Value.absent(),
                Value<int> position = const Value.absent(),
                Value<String> fetchedAt = const Value.absent(),
                Value<String> modelVersion = const Value.absent(),
              }) => CachedRecommendationsCompanion(
                id: id,
                trackId: trackId,
                trackName: trackName,
                trackArtist: trackArtist,
                playlistGenre: playlistGenre,
                score: score,
                explore: explore,
                position: position,
                fetchedAt: fetchedAt,
                modelVersion: modelVersion,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required String trackId,
                required String trackName,
                required String trackArtist,
                required String playlistGenre,
                required double score,
                Value<bool> explore = const Value.absent(),
                required int position,
                required String fetchedAt,
                required String modelVersion,
              }) => CachedRecommendationsCompanion.insert(
                id: id,
                trackId: trackId,
                trackName: trackName,
                trackArtist: trackArtist,
                playlistGenre: playlistGenre,
                score: score,
                explore: explore,
                position: position,
                fetchedAt: fetchedAt,
                modelVersion: modelVersion,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<
                    $CachedRecommendationsTable,
                    CachedRecommendationRow
                  >(table),
                  BaseReferences<
                    _$AppDatabase,
                    $CachedRecommendationsTable,
                    CachedRecommendationRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$CachedRecommendationsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $CachedRecommendationsTable,
      CachedRecommendationRow,
      $$CachedRecommendationsTableFilterComposer,
      $$CachedRecommendationsTableOrderingComposer,
      $$CachedRecommendationsTableAnnotationComposer,
      $$CachedRecommendationsTableCreateCompanionBuilder,
      $$CachedRecommendationsTableUpdateCompanionBuilder,
      (
        CachedRecommendationRow,
        BaseReferences<
          _$AppDatabase,
          $CachedRecommendationsTable,
          CachedRecommendationRow
        >,
      ),
      CachedRecommendationRow,
      PrefetchHooks Function()
    >;

class $AppDatabaseManager {
  final _$AppDatabase _db;
  $AppDatabaseManager(this._db);
  $$ListenEventsTableTableManager get listenEvents =>
      $$ListenEventsTableTableManager(_db, _db.listenEvents);
  $$LikedTracksTableTableManager get likedTracks =>
      $$LikedTracksTableTableManager(_db, _db.likedTracks);
  $$SettingsTableTableManager get settings =>
      $$SettingsTableTableManager(_db, _db.settings);
  $$CachedRecommendationsTableTableManager get cachedRecommendations =>
      $$CachedRecommendationsTableTableManager(_db, _db.cachedRecommendations);
}
