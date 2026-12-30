import 'dart:async';
import 'dart:convert';

import 'package:realunit_wallet/packages/config/api_config.dart';
import 'package:realunit_wallet/packages/service/dfx/dfx_auth_service.dart';
import 'package:realunit_wallet/packages/service/dfx/exceptions/api_exception.dart';
import 'package:realunit_wallet/packages/service/dfx/models/payment/buy/buy_payment_info.dart';
import 'package:realunit_wallet/packages/service/dfx/models/payment/buy/dto/real_unit_buy_confirm_dto.dart';
import 'package:realunit_wallet/packages/service/dfx/models/payment/buy/dto/real_unit_buy_dto.dart';
import 'package:realunit_wallet/packages/service/dfx/models/payment/buy/dto/real_unit_buy_payment_info_dto.dart';
import 'package:realunit_wallet/styles/currency.dart';

class RealUnitBuyPaymentInfoService extends DFXAuthService {
  static const _buyPaymentInfoPath = '/v1/realunit/buy';
  static String _confirmPaymentPath(int id) => '/v1/realunit/buy/$id/confirm';
  static String _deactivatePaymentPath(String quoteReference) =>
      '/v1/realunit/buy/$quoteReference/deactivate';
  static const _httpTimeout = Duration(seconds: 20);

  RealUnitBuyPaymentInfoService(super.appStore, super.walletService);

  Future<BuyPaymentInfo> getPaymentInfo(num amount, {Currency currency = Currency.chf}) async {
    final buyDto = RealUnitBuyDto(amount: amount, currency: currency);

    final uri = buildUri(host, _buyPaymentInfoPath);
    final response = await authenticatedPut(
      uri,
      headers: {
        'Content-Type': 'application/json',
      },
      body: jsonEncode(buyDto.toJson()),
    );

    if (response.statusCode == 200) {
      final json = jsonDecode(response.body) as Map<String, dynamic>;
      final responseDto = RealUnitBuyPaymentInfoDto.fromJson(json);

      return BuyPaymentInfo(
        id: responseDto.id,
        iban: responseDto.iban,
        bic: responseDto.bic,
        name: responseDto.name,
        street: responseDto.street,
        number: responseDto.number,
        zip: responseDto.zip,
        city: responseDto.city,
        country: responseDto.country,
        currency: responseDto.currency,
        paymentRequest: responseDto.paymentRequest,
        remittanceInfo: responseDto.remittanceInfo,
        isValid: responseDto.isValid,
        amount: responseDto.amount,
        minVolume: responseDto.minVolume,
        maxVolume: responseDto.maxVolume,
        error: responseDto.error,
      );
    } else if (response.statusCode == 403) {
      throw ApiException.fromBody(response.body, httpStatusCode: response.statusCode);
    } else {
      throw ApiException.fromBody(response.body, httpStatusCode: response.statusCode);
    }
  }

  Future<RealUnitBuyConfirmDto> confirmPayment(int id) async {
    final uri = buildUri(host, _confirmPaymentPath(id));

    final response = await authenticatedPut(
      uri,
    );

    if (response.statusCode != 200 && response.statusCode != 201) {
      throw ApiException.fromBody(response.body, httpStatusCode: response.statusCode);
    }

    final json = jsonDecode(response.body) as Map<String, dynamic>;
    final responseDto = RealUnitBuyConfirmDto.fromJson(json);
    return responseDto;
  }

  /// Cancels the buy quote [quoteReference]. Any 2xx answer is a success.
  /// Fails with a [TimeoutException] after [_httpTimeout], so the page that
  /// waits for it is never locked for good. A refusal is an [ApiException]
  /// whose message is the API's own text, or empty when the API sent none.
  Future<void> deactivateQuote(String quoteReference) async {
    final uri = buildUri(host, _deactivatePaymentPath(quoteReference));
    final response = await authenticatedPut(uri).timeout(_httpTimeout);

    if (response.statusCode >= 200 && response.statusCode < 300) return;

    final error = ApiException.fromBody(response.body, httpStatusCode: response.statusCode);
    if (error.runtimeType == ApiException && _apiMessage(response.body) == null) {
      // fromJson fills a missing message with an English placeholder; the
      // page shows its own sentence instead.
      throw ApiException(statusCode: error.statusCode, code: error.code, message: '');
    }
    throw error;
  }

  static String? _apiMessage(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) {
        return ApiException.userFacingMessageFromJson(decoded['message']);
      }
    } on FormatException {
      // Not JSON: the API sent no text.
    }
    return null;
  }
}
