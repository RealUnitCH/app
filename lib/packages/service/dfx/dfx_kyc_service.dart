import 'dart:convert';
import 'dart:developer' as developer;

import 'package:realunit_wallet/packages/config/api_config.dart';
import 'package:realunit_wallet/packages/service/dfx/dfx_auth_service.dart';
import 'package:realunit_wallet/packages/service/dfx/exceptions/api_exception.dart';
import 'package:realunit_wallet/packages/service/dfx/exceptions/kyc_session_refused_exception.dart';
import 'package:realunit_wallet/packages/service/dfx/models/kyc/dto/kyc_financial_data_dto.dart';
import 'package:realunit_wallet/packages/service/dfx/models/kyc/dto/kyc_level_dto.dart';
import 'package:realunit_wallet/packages/service/dfx/models/kyc/dto/kyc_session_dto.dart';
import 'package:realunit_wallet/packages/service/dfx/models/kyc/kyc_level.dart';
import 'package:realunit_wallet/packages/service/dfx/models/user/dto/user_dto.dart';
import 'package:realunit_wallet/styles/language.dart';

class DfxKycService extends DFXAuthService {
  static const _userPath = '/v2/user';
  static const _kycPath = 'v2/kyc';

  DfxKycService(super.appStore, super.walletService);

  /// Throws [KycSessionRefused] when [url] is not on the configured API host.
  ///
  /// The settings name and address edits call this as soon as they receive
  /// the session URL, so a refused URL shows their load error instead of a
  /// form that could never be submitted.
  void checkSessionUrl(String url) {
    _sessionUri(url);
  }

  /// Parses a session URL from `startStep()` / `continueKyc()` and accepts it
  /// only when its scheme and authority match the configured API host, so the
  /// authenticated request stays on that host; any other URL throws
  /// [KycSessionRefused] before a request is sent. [queryParams] are merged
  /// into the existing query with the URI builder.
  Uri _sessionUri(String url, [Map<String, String>? queryParams]) {
    final uri = Uri.tryParse(url);
    final api = buildUri(host, '');
    if (uri == null || uri.scheme != api.scheme || uri.authority != api.authority) {
      developer.log('KYC session URL is not on the configured API host', name: 'DfxKycService');
      throw const KycSessionRefused();
    }
    if (queryParams == null) return uri;
    return uri.replace(queryParameters: {...uri.queryParameters, ...queryParams});
  }

  Future<UserDto> getUser() async {
    final uri = buildUri(host, _userPath);
    final response = await authenticatedGet(
      uri,
      headers: {
        'Content-Type': 'application/json',
      },
    );

    if (response.statusCode != 200 && response.statusCode != 201) {
      final errorJson = jsonDecode(response.body) as Map<String, dynamic>;
      throw ApiException.fromJson(errorJson, httpStatusCode: response.statusCode);
    }

    final json = jsonDecode(response.body) as Map<String, dynamic>;
    return UserDto.fromJson(json);
  }

  Future<KycLevelDto> getKycStatus({String? context}) async {
    final user = await getUser();

    final queryParams = <String, String>{};
    if (context != null) queryParams['context'] = context;
    final uri = buildUri(host, _kycPath, queryParams.isNotEmpty ? queryParams : null);
    final response = await authenticatedGet(
      uri,
      headers: {
        'Content-Type': 'application/json',
        'x-kyc-code': user.kyc.hash,
      },
    );

    if (response.statusCode != 200 && response.statusCode != 201) {
      final errorJson = jsonDecode(response.body) as Map<String, dynamic>;
      throw ApiException.fromJson(errorJson, httpStatusCode: response.statusCode);
    }

    final json = jsonDecode(response.body) as Map<String, dynamic>;
    return KycLevelDto.fromJson(json);
  }

  Future<KycSessionDto> continueKyc({String? context}) async {
    final user = await getUser();

    final queryParams = <String, String>{};
    if (context != null) queryParams['context'] = context;
    final uri = buildUri(host, _kycPath, queryParams.isNotEmpty ? queryParams : null);
    final response = await authenticatedPut(
      uri,
      headers: {
        'Content-Type': 'application/json',
        'x-kyc-code': user.kyc.hash,
      },
    );

    if (response.statusCode != 200 && response.statusCode != 201) {
      final errorJson = jsonDecode(response.body) as Map<String, dynamic>;
      throw ApiException.fromJson(errorJson, httpStatusCode: response.statusCode);
    }

    final json = jsonDecode(response.body) as Map<String, dynamic>;
    return KycSessionDto.fromJson(json);
  }

  /// sets the given KycStep in progress as the currentStep
  Future<KycSessionDto> startStep(KycStepName stepName) async {
    final user = await getUser();

    final uri = buildUri(host, '$_kycPath/${stepName.value}');
    final response = await authenticatedGet(
      uri,
      headers: {
        'Content-Type': 'application/json',
        'x-kyc-code': user.kyc.hash,
      },
    );

    if (response.statusCode != 200 && response.statusCode != 201) {
      final errorJson = jsonDecode(response.body) as Map<String, dynamic>;
      throw ApiException.fromJson(errorJson, httpStatusCode: response.statusCode);
    }

    final json = jsonDecode(response.body) as Map<String, dynamic>;
    return KycSessionDto.fromJson(json);
  }

  Future<void> updateUser(Map<String, dynamic> body) async {
    final uri = buildUri(host, _userPath);
    final response = await authenticatedPut(
      uri,
      headers: {
        'Content-Type': 'application/json',
      },
      body: jsonEncode(body),
    );

    if (response.statusCode != 200 && response.statusCode != 201) {
      final errorJson = jsonDecode(response.body) as Map<String, dynamic>;
      throw ApiException.fromJson(errorJson, httpStatusCode: response.statusCode);
    }
  }

  /// similar to `updateUser()` but is used to set/update data of a user by using the provided session url from `startStep()` or `continueKyc()`
  Future<void> setData(String url, Map<String, dynamic> body) async {
    final uri = _sessionUri(url);
    final user = await getUser();

    final response = await authenticatedPut(
      uri,
      headers: {
        'Content-Type': 'application/json',
        'x-kyc-code': user.kyc.hash,
      },
      body: jsonEncode(body),
    );

    if (response.statusCode != 200 && response.statusCode != 201) {
      final errorJson = jsonDecode(response.body) as Map<String, dynamic>;
      throw ApiException.fromJson(errorJson, httpStatusCode: response.statusCode);
    }
    return;
  }

  Future<void> request2FaCode() async {
    final user = await getUser();

    final uri = buildUri(host, '$_kycPath/2fa', {'level': 'Strict'});
    final response = await authenticatedPost(
      uri,
      headers: {
        'Content-Type': 'application/json',
        'x-kyc-code': user.kyc.hash,
      },
    );

    if (response.statusCode != 200 && response.statusCode != 201) {
      final errorJson = jsonDecode(response.body) as Map<String, dynamic>;
      throw ApiException.fromJson(errorJson, httpStatusCode: response.statusCode);
    }
    return;
  }

  Future<void> verify2FaCode(String code) async {
    final user = await getUser();

    final uri = buildUri(host, '$_kycPath/2fa/verify');
    final response = await authenticatedPost(
      uri,
      headers: {
        'Content-Type': 'application/json',
        'x-kyc-code': user.kyc.hash,
      },
      body: jsonEncode({'token': code}),
    );

    if (response.statusCode != 200 && response.statusCode != 201) {
      final errorJson = jsonDecode(response.body) as Map<String, dynamic>;
      throw ApiException.fromJson(errorJson, httpStatusCode: response.statusCode);
    }
    return;
  }

  Future<KycFinancialOutData> getFinancialData(
    String url, {
    Language language = Language.de,
  }) async {
    final uri = _sessionUri(url, {'lang': language.code});
    final user = await getUser();

    final response = await authenticatedGet(
      uri,
      headers: {
        'Content-Type': 'application/json',
        'x-kyc-code': user.kyc.hash,
      },
    );

    if (response.statusCode != 200 && response.statusCode != 201) {
      final errorJson = jsonDecode(response.body) as Map<String, dynamic>;
      throw ApiException.fromJson(errorJson, httpStatusCode: response.statusCode);
    }

    final json = jsonDecode(response.body) as Map<String, dynamic>;
    return KycFinancialOutData.fromJson(json);
  }

  Future<void> setFinancialData(String url, List<KycFinancialResponse> responses) async {
    final uri = _sessionUri(url);
    final user = await getUser();

    final response = await authenticatedPut(
      uri,
      headers: {
        'Content-Type': 'application/json',
        'x-kyc-code': user.kyc.hash,
      },
      body: jsonEncode({
        'responses': responses.map((r) => r.toJson()).toList(),
      }),
    );

    if (response.statusCode != 200 && response.statusCode != 201) {
      final errorJson = jsonDecode(response.body) as Map<String, dynamic>;
      throw ApiException.fromJson(errorJson, httpStatusCode: response.statusCode);
    }
  }
}
