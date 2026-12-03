import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'auth_service.dart';
import 'campus/campus_clients.dart';
import 'campus/campus_errors.dart';
import 'campus/emap_account_cache.dart';
import 'campus/emap_client.dart';
import 'storage_service.dart';
import 'third_party_auth_service.dart';

Map<String, String> _select(Map<String, dynamic> row, List<String> keys) => {
      for (final key in keys)
        if (row[key] is String || row[key] is num || row[key] is bool)
          key: row[key].toString(),
    };

class EgateActivity {
  EgateActivity(Map<String, dynamic> row)
      : fields = _select(row, const [
          'WID',
          'HDBH',
          'HDMC',
          'HDLX',
          'HDLX_DISPLAY',
          'HDSJ',
          'HDDD',
          'HDJS',
          'CJRS',
          'HDRS',
          'SFBM',
          'SFBM_DISPLAY',
          'BMZT',
          'BMZT_DISPLAY',
          'HDJB',
          'HDJB_DISPLAY',
        ]);
  final Map<String, String> fields;
  String operator [](String k) => fields[k] ?? '';
  String get id => this['HDBH'].isNotEmpty ? this['HDBH'] : this['WID'];
  String get name => this['HDMC'];
  String get status => [
        this['BMZT_DISPLAY'],
        this['SFBM_DISPLAY'],
        this['BMZT'],
        this['SFBM'],
      ].firstWhere((value) => value.isNotEmpty, orElse: () => '');
  bool get canRegister =>
      id.isNotEmpty &&
      !registered &&
      const {'可报名', '允许报名', '可以报名', '未报名', '报名中', '立即报名', '进行中'}
          .contains(status);
  bool get registered =>
      status == '已报名' ||
      this['SFBM_DISPLAY'] == '已报名' ||
      this['SFBM'] == '已报名';
}

class EgateAppSignRecord {
  const EgateAppSignRecord({
    String wid = '',
    String activityName = '',
    String typeDisplay = '',
    String statusDisplay = '',
    String? date,
  })  : _wid = wid,
        _activityName = activityName,
        _typeDisplay = typeDisplay,
        _statusDisplay = statusDisplay,
        _date = date,
        fields = const {};

  EgateAppSignRecord.fromJson(Map<String, dynamic> row)
      : fields = _select(row, const [
          'WID',
          'HDBH',
          'HDMC',
          'HDLX_DISPLAY',
          'HDZT_DISPLAY',
          'SQRQ',
          'RCQD',
          'LCQD',
          'RCQD_DISPLAY',
          'LCQD_DISPLAY',
        ]),
        _wid = null,
        _activityName = null,
        _typeDisplay = null,
        _statusDisplay = null,
        _date = null;

  final Map<String, String> fields;
  final String? _wid, _activityName, _typeDisplay, _statusDisplay, _date;

  String get wid => fields['WID'] ?? _wid ?? '';
  String get activityName => fields['HDMC'] ?? _activityName ?? '';
  String get typeDisplay => fields['HDLX_DISPLAY'] ?? _typeDisplay ?? '';
  String get statusDisplay => fields['HDZT_DISPLAY'] ?? _statusDisplay ?? '';
  String? get date => fields['SQRQ'] ?? _date;
  String get entrance => fields['RCQD_DISPLAY'] ?? fields['RCQD'] ?? '';
  String get exit => fields['LCQD_DISPLAY'] ?? fields['LCQD'] ?? '';
}

class EgateAppService extends EmapAccountCache {
  // Independent embedders and test subclasses can construct an activity service
  // directly from account services; the app injects its shared EMAP client via
  // [EgateAppService.withClient].
  EgateAppService(
    AuthService auth,
    StorageService storage,
    ThirdPartyAuthService bindings,
  ) : this._fromClients(CampusClients(auth, bindings), storage, bindings);

  EgateAppService._fromClients(
    CampusClients clients,
    StorageService storage,
    ThirdPartyAuthService bindings,
  )   : _ownedClients = clients,
        client = clients.emap,
        studentId = (() => bindings.idsStudentId),
        super(
          'student_activities',
          storage,
          clients.emap.session.identity,
          Listenable.merge([clients.auth, bindings]),
        );

  EgateAppService.withClient(
    this.client,
    StorageService storage,
    Listenable accounts,
    this.studentId,
  )   : _ownedClients = null,
        super('student_activities', storage, client.session.identity, accounts);

  final CampusClients? _ownedClients;
  final EmapClient client;
  final String Function() studentId;
  static const _app = 'xshdapp', _id = '4770201649822494';

  List<Map<String, dynamic>> _cached(String key) =>
      (values[key] as List? ?? []).whereType<Map<String, dynamic>>().toList();

  String? get signMessage => values['message'] as String?;
  List<EgateActivity> get recent =>
      _cached('recent').map(EgateActivity.new).toList();
  List<EgateActivity> get all => _cached('all').map(EgateActivity.new).toList();
  List<EgateAppSignRecord> get history =>
      _cached('history').map(EgateAppSignRecord.fromJson).toList();

  Future<String> fetchSignMessage() async {
    final rev = revision;
    final data = (await client.getAction(
      app: _app,
      appId: _id,
      path: 'xshdApply/dqnxxqgrhz.do',
    ))['data'];
    if (data is! List) throw CampusRequestException.invalid;
    final text = data
        .whereType<Map<String, dynamic>>()
        .map((r) => r['BT'])
        .whereType<String>()
        .join('\n');
    await save(rev, 'message', text);
    return text;
  }

  Future<List<EgateAppSignRecord>> fetchSignHistory() async {
    final rev = revision;
    final student = studentId();
    if (student.isEmpty) {
      throw const CampusRequestException(
        CampusErrorKind.idsNotBound,
        '请重新绑定含学号的 IDS 账号',
      );
    }
    // The old controller guarantees rows but does not require totalSize in
    // its response. Preserve compatibility with both model shapes.
    final records = <EgateAppSignRecord>[];
    for (var page = 1; page <= 20; page++) {
      check(rev);
      final result = await client.queryModel(
        app: _app,
        appId: _id,
        module: 'hdll',
        model: 'cxhdsqxx',
        pageSize: 50,
        pageNumber: page,
        extraForm: {'XSBH': student},
        allowMissingTotalSize: true,
      );
      records.addAll(result.rows.map(EgateAppSignRecord.fromJson));
      final hasExplicitTotal = result.totalSize != result.rows.length;
      if (result.rows.length < 50 ||
          (hasExplicitTotal && records.length >= result.totalSize)) {
        break;
      }
    }
    await save(rev, 'history', records.map((r) => r.fields).toList());
    return records;
  }

  Future<List<EgateActivity>> fetchRecentActivities() async {
    final rev = revision;
    final result = await client.queryModel(
      app: _app,
      appId: _id,
      module: 'hdll',
      model: 'cxjqjxhd',
      pageSize: 50,
      allowMissingTotalSize: true,
    );
    final list = result.rows.map(EgateActivity.new).toList();
    await save(rev, 'recent', list.map((r) => r.fields).toList());
    return list;
  }

  Future<({List<EgateActivity> rows, bool hasNext})> fetchAllActivities(
    int page,
  ) async {
    final rev = revision;
    const size = 20;
    final result = await client.queryModel(
      app: _app,
      appId: _id,
      module: 'hdll',
      model: 'hdllxxcx',
      pageSize: size,
      pageNumber: page,
      allowMissingTotalSize: true,
    );
    final list = result.rows.map(EgateActivity.new).toList();
    if (page == 1) {
      await save(rev, 'all', list.map((r) => r.fields).toList());
    }
    return (
      rows: list,
      hasNext: (result.totalSize < 0 ||
              (result.totalSize == result.rows.length &&
                  result.rows.length == size))
          ? list.length == size
          : page * size < result.totalSize,
    );
  }

  Future<String> registerActivity(EgateActivity activity) async {
    if (!activity.canRegister) {
      throw const CampusRequestException(
        CampusErrorKind.rejected,
        '请在网页版确认报名资格',
      );
    }
    final reply = await client.postAction(
      app: _app,
      appId: _id,
      path: 'MobileXshdController/xshdbm.do',
      form: {'HDBH': activity.id, 'FKPZ': ''},
      singleSubmission: true,
    );
    final data = reply['datas'];
    if (data is Map &&
        data['MSG'] is String &&
        (data['MSG'] as String).trim().isNotEmpty) {
      return _checkActionReply(data['MSG'] as String, code: reply['code']);
    }
    throw CampusRequestException.invalid;
  }

  Future<String> submitCheckin(String wid) async {
    if (wid.trim().isEmpty) {
      throw const CampusRequestException(
        CampusErrorKind.rejected,
        '签到内容不能为空',
      );
    }
    final raw = (await client.submitTextOnce(
      app: _app,
      appId: _id,
      path: 'MobileXshdController/xsqd.do',
      form: {'WID': wid.trim()},
    ))
        .trim();
    if (raw.isEmpty) return _unverifiedCheckin;
    try {
      final parsed = jsonDecode(raw);
      if (parsed is Map) {
        final data = parsed['datas'];
        final message = (data is Map ? data['MSG'] : null) ?? parsed['message'] ?? parsed['msg'];
        if (message is String && message.trim().isNotEmpty) {
          return _checkActionReply(message, code: parsed['code']);
        }
        return _checkActionReply(
          _unverifiedCheckin,
          code: parsed['code'],
          rejectionFallback: '学校系统未接受签到请求',
        );
      }
    } on FormatException {
      return _checkActionReply(raw);
    }
    return _checkActionReply(raw);
  }

  static const _unverifiedCheckin = '请求已提交，请刷新签到记录确认结果';
  static final _actionRejection = RegExp(
    r'失败|名额已满|未成功|不能报名|无法报名|不可报名|不允许|已结束|未开始|未开放|'
    r'无效|错误|过期|不在.*范围',
  );
  static final _actionSuccess = RegExp(r'^(报名成功|签到成功)(?:$|[！!。；，,：:])');

  static bool actionConfirmed(String message) => _actionSuccess.hasMatch(message.trim());

  static String _checkActionReply(
    String message, {
    Object? code,
    String? rejectionFallback,
  }) {
    if ((code != null && code.toString() != '0') || _actionRejection.hasMatch(message)) {
      throw CampusRequestException(
        CampusErrorKind.rejected,
        rejectionFallback ?? message,
      );
    }
    return message;
  }

  @override
  void dispose() {
    super.dispose();
    _ownedClients?.dispose();
  }
}
