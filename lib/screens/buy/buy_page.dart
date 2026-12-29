import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:realunit_wallet/generated/i18n.dart';
import 'package:realunit_wallet/packages/service/dfx/dfx_brokerbot_service.dart';
import 'package:realunit_wallet/packages/service/dfx/real_unit_buy_payment_info_service.dart';
import 'package:realunit_wallet/screens/buy/cubits/buy_converter/buy_converter_cubit.dart';
import 'package:realunit_wallet/screens/buy/cubits/buy_payment_info/buy_payment_info_cubit.dart';
import 'package:realunit_wallet/screens/buy/widgets/payment_action_button.dart';
import 'package:realunit_wallet/screens/buy/widgets/payment_converter.dart';
import 'package:realunit_wallet/screens/buy/widgets/payment_information.dart';
import 'package:realunit_wallet/screens/settings/bloc/settings_bloc.dart';
import 'package:realunit_wallet/setup/di.dart';
import 'package:realunit_wallet/widgets/scrollable_actions_layout.dart';

class BuyPage extends StatelessWidget {
  const BuyPage({super.key});

  @override
  Widget build(BuildContext context) {
    final currency = context.read<SettingsBloc>().state.currency;
    return MultiBlocProvider(
      providers: [
        BlocProvider(
          create: (_) {
            final cubit = BuyConverterCubit(
              getIt<DfxBrokerbotService>(),
              currency: currency,
            );
            unawaited(cubit.onFiatChanged('300'));
            return cubit;
          },
        ),
        BlocProvider(
          create: (_) => BuyPaymentInfoCubit(
            getIt<RealUnitBuyPaymentInfoService>(),
          ),
        ),
      ],
      child: MultiBlocListener(
        listeners: [
          BlocListener<SettingsBloc, SettingsState>(
            listenWhen: (previous, current) => previous.currency != current.currency,
            listener: (context, settingsState) {
              final cubit = context.read<BuyConverterCubit>();
              if (cubit.state.currency == settingsState.currency) return;
              unawaited(cubit.onCurrencyChanged(settingsState.currency));
            },
          ),
          // A keystroke in either field makes the quote on screen belong to
          // an earlier value at once, not only when the debounced conversion
          // has answered: drop it (and cancel a quote still in flight) so
          // Confirm cannot bind it in between. A conversion result changes a
          // field too; this listener belongs to an ancestor of the view, so it
          // is subscribed first and its clear runs before the view's listener
          // asks for the quote of that result.
          BlocListener<BuyConverterCubit, BuyConverterState>(
            listenWhen: (previous, current) =>
                previous.fiatText != current.fiatText ||
                previous.sharesText != current.sharesText,
            listener: (context, _) => context.read<BuyPaymentInfoCubit>().clear(),
          ),
        ],
        child: const BuyView(),
      ),
    );
  }
}

class BuyView extends StatefulWidget {
  const BuyView({super.key});

  @override
  State<BuyView> createState() => _BuyViewState();
}

class _BuyViewState extends State<BuyView> {
  final TextEditingController _amountController = TextEditingController();
  final TextEditingController _resultController = TextEditingController();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          S.of(context).buyRealu,
        ),
      ),
      body: BlocConsumer<BuyConverterCubit, BuyConverterState>(
        listenWhen: (prev, next) =>
            prev.currency != next.currency || (prev.loading && !next.loading),
        listener: (context, state) {
          final payment = context.read<BuyPaymentInfoCubit>();
          // Drop the previous quote before a new fetch so Confirm cannot
          // bind an old Success while getPaymentInfo is in flight (it does
          // not emit Loading over Success).
          payment.clear();
          if (state.loading) return;
          _syncController(_amountController, state.fiatText);
          _syncController(_resultController, state.sharesText);
          // An empty field is no amount to quote: asking for one would quote
          // zero and show the minimum notice for a field the user cleared.
          if (state.quoteAmountText.trim().isEmpty) return;
          // The quote charges the Rappen-exact payable of the conversion,
          // not the field text: the field keeps what the user typed.
          unawaited(
            payment.getPaymentInfo(
              amount: state.quoteAmountText,
              currency: state.currency,
            ),
          );
        },
        builder: (context, state) {
          return GestureDetector(
            onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
            child: Padding(
              padding: const .symmetric(horizontal: 20.0),
              child: SafeArea(
                child: ScrollableActionsLayout(
                  centerBody: false,
                  body: Column(
                    crossAxisAlignment: .start,
                    mainAxisAlignment: .start,
                    children: [
                      PaymentConverter(
                        amountController: _amountController,
                        resultController: _resultController,
                      ),
                      const SizedBox(height: 32),
                      const PaymentInformation(),
                    ],
                  ),
                  actions: [
                    const PaymentActionButton(),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  void dispose() {
    _amountController.dispose();
    _resultController.dispose();
    super.dispose();
  }

  void _syncController(TextEditingController controller, String newValue) {
    if (controller.text == newValue) return;

    controller.value = controller.value.copyWith(
      text: newValue,
      selection: .collapsed(offset: newValue.length),
      composing: .empty,
    );
  }
}
