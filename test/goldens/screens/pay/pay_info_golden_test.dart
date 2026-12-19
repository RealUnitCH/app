import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/packages/wallet/wallet.dart';
import 'package:realunit_wallet/screens/home/bloc/home_bloc.dart';
import 'package:realunit_wallet/screens/pay/pay_info_page.dart';

import '../../../helper/helper.dart';

class _BitboxWallet extends Fake implements BitboxWallet {
  @override
  WalletType get walletType => WalletType.bitbox;
}

void main() {
  late MockHomeBloc homeBloc;

  setUp(() {
    homeBloc = MockHomeBloc();
    when(() => homeBloc.state).thenReturn(
      HomeState(
        hasWallet: true,
        openWallet: SoftwareViewWallet(
          1,
          'Software',
          '0x0000000000000000000000000000000000000001',
        ),
      ),
    );
  });

  goldenTest(
    'pay info disclosure',
    fileName: 'pay_info_page',
    constraints: phoneConstraints,
    builder: () => wrapForGolden(
      BlocProvider<HomeBloc>.value(value: homeBloc, child: const PayInfoPage()),
    ),
  );

  goldenTest(
    'pay info when pay is not offered',
    fileName: 'pay_info_page_pay_unavailable',
    constraints: phoneConstraints,
    builder: () {
      when(() => homeBloc.state).thenReturn(
        HomeState(hasWallet: true, openWallet: _BitboxWallet()),
      );
      return wrapForGolden(
        BlocProvider<HomeBloc>.value(value: homeBloc, child: const PayInfoPage()),
      );
    },
  );

  // GET /v2/user reports capabilities.canPayWithRealUnit false: the pay route
  // (also reached from a payment link) shows the API's refusal instead of the
  // pay flow.
  goldenTest(
    'pay info when the API does not allow pay for the account',
    fileName: 'pay_info_page_pay_not_allowed',
    constraints: phoneConstraints,
    builder: () => wrapForGolden(const PayNotAllowedPage()),
  );
}
