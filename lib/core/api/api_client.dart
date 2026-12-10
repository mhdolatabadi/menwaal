import 'package:menval/features/calendar_connections/calendar_connections.dart';
import 'package:menval/features/calendar/calendar_events_controller.dart';
import 'package:menval/features/habits/habits_controller.dart';
import 'package:menval/core/offline/offline_read_cache.dart';
import 'package:menval/features/search/search.dart';
import 'package:menval/features/portability/export_api.dart';
import 'package:menval/features/scrum/scrum.dart';
import 'package:menval/features/time_tracking/time_tracking.dart';

import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:http/http.dart' as http;
import 'package:menval/features/auth/data/auth_models.dart';
import 'package:menval/features/labels/data/label.dart';
import 'package:menval/features/projects/data/project.dart';
import 'package:menval/features/tasks/data/task.dart';

class ApiException implements Exception {
  const ApiException(this.message, {this.statusCode, this.code});

  final String message;
  final int? statusCode;

  /// Machine-readable error from the API body, for example `email_taken`.
  final String? code;

  bool get isUnauthorized => statusCode == 401;

  @override
  String toString() => message;
}

abstract interface class AuthApi {
  Future<AuthSession> register({
    required String email,
    required String password,
  });
  Future<AuthSession> login({required String email, required String password});
  Future<AuthUser> me(String token);
}

/// Fields for a new project, or the fields to change on an existing one.
class ProjectDraft {
  const ProjectDraft({
    this.name,
    this.color,
    this.parentId,
    this.moveParent = false,
    this.isFavorite,
    this.isArchived,
    this.sortOrder,
    this.kind,
  });

  final String? name;
  final String? color;
  final String? parentId;

  /// On update: move under [parentId], or to the top level when it is null.
  final bool moveParent;
  final bool? isFavorite;
  final bool? isArchived;
  final int? sortOrder;
  final ProjectKind? kind;

  Map<String, Object?> toJson() => {
    'name': ?name,
    'color': ?color,
    // The API reads an empty parent_id as "move to the top level".
    if (moveParent || parentId != null) 'parent_id': parentId ?? '',
    'is_favorite': ?isFavorite,
    'is_archived': ?isArchived,
    'sort_order': ?sortOrder,
    if (kind != null) 'kind': kind!.name,
  };
}

abstract interface class ProjectsApi {
  /// Every project of the account, archived ones included.
  Future<List<Project>> listProjects(String token);
  Future<Project> createProject(String token, ProjectDraft draft);
  Future<Project> updateProject(String token, String id, ProjectDraft changes);
  Future<void> deleteProject(String token, String id);
}

/// Fields for a new task, or the fields to change on an existing one.
class TaskDraft {
  const TaskDraft({
    this.projectId,
    this.sectionId,
    this.parentId,
    this.dates,
    this.title,
    this.description,
    this.priority,
    this.sortOrder,
    this.labelIds,
  });

  final String? projectId;

  /// A section of the task's project; an empty string takes the task out of
  /// its section.
  final String? sectionId;

  /// The task to nest under; an empty string makes the task top-level.
  final String? parentId;

  /// Sets due, deadline and duration together; null leaves them alone.
  final TaskDates? dates;
  final String? title;

  /// An empty string clears the description.
  final String? description;
  final TaskPriority? priority;
  final int? sortOrder;

  /// Replaces the task's labels; null leaves them alone.
  final List<String>? labelIds;

  Map<String, Object?> toJson() => {
    'project_id': ?projectId,
    'section_id': ?sectionId,
    'parent_id': ?parentId,
    ...?dates?.toJson(),
    'title': ?title,
    'description': ?description,
    if (priority != null) 'priority': priority!.level,
    'sort_order': ?sortOrder,
    'label_ids': ?labelIds,
  };
}

abstract interface class LabelsApi {
  /// The owner's labels: favourites first, then in order.
  Future<List<Label>> listLabels(String token);
  Future<Label> createLabel(String token, LabelDraft draft);
  Future<Label> updateLabel(String token, String id, LabelDraft changes);

  /// Removes the label from every task; the tasks stay.
  Future<void> deleteLabel(String token, String id);

  /// Open tasks with the label, from every active project.
  Future<List<Task>> listLabelTasks(String token, String labelId);
}

abstract interface class TasksApi {
  /// The project's tasks in order; completed ones only when asked.
  Future<List<Task>> listTasks(
    String token,
    String projectId, {
    bool showCompleted = false,
  });

  /// Open tasks due from [from] to [to] (inclusive; no [from] means
  /// everything overdue up to [to]) across the active projects, earliest
  /// first. The caller picks "today" in its own zone.
  Future<List<Task>> listDueTasks(
    String token, {
    DateTime? from,
    required DateTime to,
  });
  Future<Task> createTask(String token, TaskDraft draft);
  Future<Task> updateTask(String token, String id, TaskDraft changes);
  Future<Task> closeTask(String token, String id);
  Future<Task> reopenTask(String token, String id);

  /// Soft-deletes the task; [restoreTask] brings it back.
  Future<void> deleteTask(String token, String id);
  Future<Task> restoreTask(String token, String id);
  Future<void> reorderTasks(String token, String projectId, List<String> ids);

  /// Gives all [ids] the same [due] (null: no date), keeping their other
  /// fields; returns them in the same order.
  Future<List<Task>> rescheduleTasks(
    String token,
    List<String> ids,
    TaskDue? due,
  );
}

abstract interface class SectionsApi {
  Future<List<Section>> listSections(String token, String projectId);
  Future<Section> createSection(String token, String projectId, String name);
  Future<Section> updateSection(
    String token,
    String id, {
    String? name,
    bool? isCollapsed,
  });

  /// Deletes a section; its tasks stay in the project unless [deleteTasks].
  Future<void> deleteSection(
    String token,
    String id, {
    bool deleteTasks = false,
  });
  Future<void> reorderSections(
    String token,
    String projectId,
    List<String> ids,
  );
}

/// Talks to the Menval API. Feature interfaces are implemented here so that
/// one HTTP client serves the whole app.
class ApiClient
    implements
        AuthApi,
        ProjectsApi,
        TasksApi,
        SectionsApi,
        LabelsApi,
        TimeApi,
        HabitsApi,
        ScrumApi,
        SearchApi,
        ExportApi,
        CalendarConnectionsApi,
        CalendarEventsApi {
  ApiClient(this.baseUri, {http.Client? client, this.offlineCache})
    : _client = client ?? http.Client();

  @override
  Future<Map<String, dynamic>> timeRequest(
    String token,
    String method,
    String path, {
    Map<String, Object?>? body,
  }) async {
    final uri = Uri.parse(path);
    return (await _send(
          method,
          uri.path,
          token: token,
          body: body,
          query: uri.queryParameters,
        ))
        as Map<String, dynamic>;
  }

  @override
  Future<Map<String, dynamic>> agileRequest(
    String token,
    String method,
    String path, {
    Map<String, Object?>? body,
  }) => timeRequest(token, method, path, body: body);

  @override
  Future<Map<String, dynamic>> calendarRequest(
    String token,
    String method,
    String path, {
    Map<String, Object?>? body,
  }) => searchRequest(token, method, path, body: body);

  @override
  Future<Map<String, dynamic>> eventRequest(
    String token,
    String method,
    String path, {
    Map<String, Object?>? body,
  }) => searchRequest(token, method, path, body: body);

  @override
  Future<Map<String, dynamic>> habitRequest(
    String token,
    String method,
    String path, {
    Map<String, Object?>? body,
  }) => timeRequest(token, method, path, body: body);

  @override
  Future<Map<String, dynamic>> searchRequest(
    String token,
    String method,
    String path, {
    Map<String, Object?>? body,
  }) async {
    final uri = Uri.parse(path);
    final result = await _send(
      method,
      uri.path,
      token: token,
      body: body,
      query: uri.queryParameters,
    );
    return result == null
        ? <String, dynamic>{}
        : result as Map<String, dynamic>;
  }

  @override
  Future<Uint8List> exportAccount(String token) =>
      downloadAccountExport(_client, _uri('/api/v1/export'), token);

  final completedTask = ValueNotifier<Task?>(null);
  final Uri baseUri;
  final http.Client _client;
  final OfflineReadCache? offlineCache;

  Future<void> activateOfflineSession(String token) async =>
      offlineCache?.activate(baseUri, token);

  Future<void> rememberAuthenticatedIdentity(AuthSession session) async {
    final cache = offlineCache;
    if (cache == null) return;
    await cache.activate(baseUri, session.token);
    await cache.remember(
      baseUri,
      session.token,
      cache.epoch,
      _uri('/api/v1/me').toString(),
      {
        'user': {'id': session.user.id, 'email': session.user.email},
      },
    );
  }

  Future<void> clearOfflineSession() async => offlineCache?.clear();

  bool get isOffline => offlineCache?.isOffline ?? false;

  Future<bool> hasOfflineIdentity(String token) async {
    final cache = offlineCache;
    if (cache == null) return false;
    final body = cache.read(
      baseUri,
      token,
      cache.epoch,
      _uri('/api/v1/me').toString(),
    );
    if (body is! Map<String, dynamic> ||
        body['user'] is! Map<String, dynamic>) {
      return false;
    }
    final user = body['user'] as Map<String, dynamic>;
    return user['id'] is String && user['email'] is String;
  }

  Future<void> reconnect(String token) async {
    await checkHealth();
    await _send(
      'GET',
      '/api/v1/me',
      token: token,
      allowCache: false,
      clearCacheOnUnauthorized: false,
    );
    offlineCache?.reconnected();
  }

  static const _timeout = Duration(seconds: 20);

  /// Signals server-confirmed task/project mutations.
  final taskChanges = ValueNotifier<int>(0);

  Future<void> checkHealth() async {
    await _send('GET', '/api/v1/health');
  }

  @override
  Future<List<Project>> listProjects(String token) async {
    final body =
        await _send('GET', '/api/v1/projects', token: token)
            as Map<String, dynamic>;
    return [
      for (final item in body['projects'] as List<dynamic>)
        Project.fromJson(item as Map<String, dynamic>),
    ];
  }

  @override
  Future<Project> createProject(String token, ProjectDraft draft) async =>
      _project(
        await _send(
          'POST',
          '/api/v1/projects',
          token: token,
          body: draft.toJson(),
        ),
      );

  @override
  Future<Project> updateProject(
    String token,
    String id,
    ProjectDraft changes,
  ) async => _project(
    await _send(
      'PATCH',
      '/api/v1/projects/${Uri.encodeComponent(id)}',
      token: token,
      body: changes.toJson(),
    ),
  );

  @override
  Future<void> deleteProject(String token, String id) async {
    await _send(
      'DELETE',
      '/api/v1/projects/${Uri.encodeComponent(id)}',
      token: token,
    );
  }

  @override
  Future<List<Label>> listLabels(String token) async {
    final body =
        await _send('GET', '/api/v1/labels', token: token)
            as Map<String, dynamic>;
    return [
      for (final item in body['labels'] as List<dynamic>)
        Label.fromJson(item as Map<String, dynamic>),
    ];
  }

  @override
  Future<Label> createLabel(String token, LabelDraft draft) async => _label(
    await _send('POST', '/api/v1/labels', token: token, body: draft.toJson()),
  );

  @override
  Future<Label> updateLabel(
    String token,
    String id,
    LabelDraft changes,
  ) async => _label(
    await _send(
      'PATCH',
      '/api/v1/labels/${Uri.encodeComponent(id)}',
      token: token,
      body: changes.toJson(),
    ),
  );

  @override
  Future<void> deleteLabel(String token, String id) async {
    await _send(
      'DELETE',
      '/api/v1/labels/${Uri.encodeComponent(id)}',
      token: token,
    );
  }

  @override
  Future<List<Task>> listLabelTasks(String token, String labelId) async {
    final body =
        await _send(
              'GET',
              '/api/v1/tasks',
              token: token,
              query: {'labelId': labelId},
            )
            as Map<String, dynamic>;
    return [
      for (final item in body['tasks'] as List<dynamic>)
        Task.fromJson(item as Map<String, dynamic>),
    ];
  }

  static Label _label(Object? body) => Label.fromJson(
    (body as Map<String, dynamic>)['label'] as Map<String, dynamic>,
  );

  static Project _project(Object? body) => Project.fromJson(
    (body as Map<String, dynamic>)['project'] as Map<String, dynamic>,
  );

  @override
  Future<List<Task>> listTasks(
    String token,
    String projectId, {
    bool showCompleted = false,
  }) async {
    final body =
        await _send(
              'GET',
              '/api/v1/tasks',
              token: token,
              query: {
                'projectId': projectId,
                if (showCompleted) 'showCompleted': 'true',
              },
            )
            as Map<String, dynamic>;
    return [
      for (final item in body['tasks'] as List<dynamic>)
        Task.fromJson(item as Map<String, dynamic>),
    ];
  }

  @override
  Future<List<Task>> listDueTasks(
    String token, {
    DateTime? from,
    required DateTime to,
  }) async {
    final body =
        await _send(
              'GET',
              '/api/v1/tasks',
              token: token,
              query: {
                'from': ?(from == null ? null : dateKey(from)),
                'to': dateKey(to),
              },
            )
            as Map<String, dynamic>;
    return [
      for (final item in body['tasks'] as List<dynamic>)
        Task.fromJson(item as Map<String, dynamic>),
    ];
  }

  @override
  Future<Task> createTask(String token, TaskDraft draft) async => _task(
    await _send('POST', '/api/v1/tasks', token: token, body: draft.toJson()),
  );

  @override
  Future<Task> updateTask(String token, String id, TaskDraft changes) async =>
      _task(
        await _send(
          'PATCH',
          _taskPath(id),
          token: token,
          body: changes.toJson(),
        ),
      );

  @override
  Future<Task> closeTask(String token, String id) async {
    final task = _task(
      await _send('POST', '${_taskPath(id)}/close', token: token),
    );
    completedTask.value = task;
    return task;
  }

  @override
  Future<Task> reopenTask(String token, String id) async =>
      _task(await _send('POST', '${_taskPath(id)}/reopen', token: token));

  @override
  Future<void> deleteTask(String token, String id) async {
    await _send('DELETE', _taskPath(id), token: token);
  }

  @override
  Future<Task> restoreTask(String token, String id) async =>
      _task(await _send('POST', '${_taskPath(id)}/restore', token: token));

  @override
  Future<void> reorderTasks(
    String token,
    String projectId,
    List<String> ids,
  ) async {
    await _send(
      'POST',
      '/api/v1/tasks/reorder',
      token: token,
      body: {'project_id': projectId, 'task_ids': ids},
    );
  }

  @override
  Future<List<Task>> rescheduleTasks(
    String token,
    List<String> ids,
    TaskDue? due,
  ) async {
    final body =
        await _send(
              'POST',
              '/api/v1/tasks/reschedule',
              token: token,
              body: {'task_ids': ids, 'due': due?.toJson()},
            )
            as Map<String, dynamic>;
    return [
      for (final item in body['tasks'] as List<dynamic>)
        Task.fromJson(item as Map<String, dynamic>),
    ];
  }

  @override
  Future<List<Section>> listSections(String token, String projectId) async {
    final body =
        await _send(
              'GET',
              '/api/v1/sections',
              token: token,
              query: {'projectId': projectId},
            )
            as Map<String, dynamic>;
    return [
      for (final item in body['sections'] as List<dynamic>)
        Section.fromJson(item as Map<String, dynamic>),
    ];
  }

  @override
  Future<Section> createSection(
    String token,
    String projectId,
    String name,
  ) async => _section(
    await _send(
      'POST',
      '/api/v1/sections',
      token: token,
      body: {'project_id': projectId, 'name': name},
    ),
  );

  @override
  Future<Section> updateSection(
    String token,
    String id, {
    String? name,
    bool? isCollapsed,
  }) async => _section(
    await _send(
      'PATCH',
      '/api/v1/sections/${Uri.encodeComponent(id)}',
      token: token,
      body: {'name': ?name, 'is_collapsed': ?isCollapsed},
    ),
  );

  @override
  Future<void> deleteSection(
    String token,
    String id, {
    bool deleteTasks = false,
  }) async {
    await _send(
      'DELETE',
      '/api/v1/sections/${Uri.encodeComponent(id)}',
      token: token,
      query: deleteTasks ? {'deleteTasks': 'true'} : null,
    );
  }

  @override
  Future<void> reorderSections(
    String token,
    String projectId,
    List<String> ids,
  ) async {
    await _send(
      'POST',
      '/api/v1/sections/reorder',
      token: token,
      body: {'project_id': projectId, 'section_ids': ids},
    );
  }

  static Section _section(Object? body) => Section.fromJson(
    (body as Map<String, dynamic>)['section'] as Map<String, dynamic>,
  );

  static String _taskPath(String id) =>
      '/api/v1/tasks/${Uri.encodeComponent(id)}';

  static Task _task(Object? body) => Task.fromJson(
    (body as Map<String, dynamic>)['task'] as Map<String, dynamic>,
  );

  @override
  Future<AuthSession> register({
    required String email,
    required String password,
  }) async {
    final decoded = await _send(
      'POST',
      '/api/v1/auth/register',
      body: {'email': email, 'password': password},
    );
    return AuthSession.fromJson(decoded as Map<String, dynamic>);
  }

  @override
  Future<AuthSession> login({
    required String email,
    required String password,
  }) async {
    final decoded = await _send(
      'POST',
      '/api/v1/auth/login',
      body: {'email': email, 'password': password},
    );
    return AuthSession.fromJson(decoded as Map<String, dynamic>);
  }

  /// Upgrade a still-valid pre-refresh-token session on app startup.
  Future<AuthSession> renewSession(String accessToken) async {
    final result = await _send(
      'POST',
      '/api/v1/auth/renew',
      token: accessToken,
    );
    return AuthSession.fromJson(result as Map<String, dynamic>);
  }

  Future<AuthSession> refreshSession(String refreshToken) async {
    final result = await _send(
      'POST',
      '/api/v1/auth/refresh',
      body: {'refresh_token': refreshToken},
    );
    return AuthSession.fromJson(result as Map<String, dynamic>);
  }

  Future<void> revokeSession(String refreshToken) async {
    await _send(
      'POST',
      '/api/v1/auth/revoke',
      body: {'refresh_token': refreshToken},
    );
  }

  @override
  Future<AuthUser> me(String token) async {
    final decoded = await _send('GET', '/api/v1/me', token: token);
    final json = decoded as Map<String, dynamic>;
    return AuthUser.fromJson(json['user'] as Map<String, dynamic>);
  }

  Uri _uri(String path, [Map<String, String>? query]) => baseUri.replace(
    path: '${baseUri.path.replaceFirst(RegExp(r'/$'), '')}$path',
    queryParameters: query == null || query.isEmpty ? null : query,
  );

  /// Sends a request and returns the decoded JSON body (null when empty).
  Future<Object?> _send(
    String method,
    String path, {
    String? token,
    Object? body,
    Map<String, String>? query,
    bool allowCache = true,
    bool clearCacheOnUnauthorized = true,
  }) async {
    final cache = offlineCache;
    final generation = cache?.epoch ?? 0;
    final cacheable =
        allowCache &&
        token != null &&
        method == 'GET' &&
        OfflineReadCache.allows(path);
    if (method != 'GET' &&
        method != 'HEAD' &&
        path != '/api/v1/auth/refresh' &&
        cache?.isOffline == true) {
      throw const ApiException(
        'حالت آفلاین فقط برای مشاهده است. ابتدا دوباره متصل شوید.',
      );
    }
    final request = http.Request(method, _uri(path, query));
    request.headers['Accept'] = 'application/json';
    if (token != null) request.headers['Authorization'] = 'Bearer $token';
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }

    final http.Response response;
    try {
      response = await http.Response.fromStream(
        await _client.send(request).timeout(_timeout),
      );
    } on Exception {
      if (cacheable) {
        final saved = cache?.read(
          baseUri,
          token,
          generation,
          request.url.toString(),
        );
        if (saved != null) {
          cache?.usedOffline();
          return saved;
        }
      }
      throw const ApiException('اتصال به سرور برقرار نشد.');
    }

    if (clearCacheOnUnauthorized &&
        response.statusCode == 401 &&
        cache?.matches(baseUri, token, generation) == true) {
      await cache?.clear();
    }
    final decoded = response.body.isEmpty
        ? null
        : _tryDecode(utf8.decode(response.bodyBytes));
    if (response.statusCode >= 200 && response.statusCode < 300) {
      if (cacheable && decoded is Map<String, dynamic>) {
        await cache?.remember(
          baseUri,
          token,
          generation,
          request.url.toString(),
          decoded,
        );
      }
      // Other confirmed writes may already have advanced the read generation.
      // Every successful write in the current session must invalidate snapshots.
      if (method != 'GET' &&
          token != null &&
          cache?.matchesScope(baseUri, token) == true) {
        await cache?.invalidateData();
      }
      if (method != 'GET' &&
          (path.startsWith('/api/v1/tasks') ||
              path.startsWith('/api/v1/projects') ||
              path.startsWith('/api/v1/sections'))) {
        taskChanges.value++;
      }
      return decoded;
    }
    final code = decoded is Map<String, dynamic>
        ? decoded['error'] as String?
        : null;
    throw ApiException(
      _messageFor(response.statusCode, code),
      statusCode: response.statusCode,
      code: code,
    );
  }

  static Object? _tryDecode(String text) {
    try {
      return jsonDecode(text);
    } on FormatException {
      return null;
    }
  }

  static String _messageFor(int status, String? code) {
    if (code == 'email_taken') return 'این ایمیل قبلا ثبت شده است.';
    if (code == 'invalid_credentials') return 'ایمیل یا رمز عبور درست نیست.';
    if (code == 'invalid_email') return 'ایمیل را درست وارد کنید.';
    if (code == 'invalid_password') {
      return 'رمز عبور باید بین ۸ تا ۷۲ کاراکتر باشد.';
    }
    if (code == 'habit_limit_reached') return 'تعداد عادت‌ها به سقف رسیده است.';
    if (code == 'invalid_loop_export') {
      return 'این فایل، خروجی CSV قابل‌ورود Loop نیست یا نام عادت‌ها تکراری است.';
    }
    if (code == 'invalid_habit') return 'مشخصات عادت درست نیست.';
    if (code == 'invalid_habit_entry') return 'این روز را نمی‌توان ثبت کرد.';
    if (status == 401) return 'نشست شما منقضی شده است. دوباره وارد شوید.';
    if (status == 404) return 'پیدا نشد.';
    if (status == 429) {
      return 'درخواست‌ها زیاد است. کمی بعد دوباره امتحان کنید.';
    }
    if (status >= 500) return 'خطای سرور. کمی بعد دوباره امتحان کنید.';
    return 'درخواست انجام نشد.';
  }
}
