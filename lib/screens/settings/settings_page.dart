import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:realunit_wallet/generated/i18n.dart';
import 'package:realunit_wallet/generated/release_info.dart';
import 'package:realunit_wallet/packages/service/dfx/real_unit_referral_service.dart';
import 'package:realunit_wallet/packages/service/wallet_service.dart';
import 'package:realunit_wallet/packages/wallet/wallet.dart';
import 'package:realunit_wallet/screens/home/bloc/home_bloc.dart';
import 'package:realunit_wallet/screens/pin/bloc/auth/pin_auth_cubit.dart';
import 'package:realunit_wallet/screens/referral/cubit/referral_eligibility_cubit.dart';
import 'package:realunit_wallet/screens/referral/widgets/referral_eligibility_resume.dart';
import 'package:realunit_wallet/screens/settings/bloc/settings_bloc.dart';
import 'package:realunit_wallet/screens/settings/widgets/settings_confirm_logout_wallet_sheet.dart';
import 'package:realunit_wallet/screens/settings/widgets/settings_section.dart';
import 'package:realunit_wallet/screens/settings/widgets/settings_version_unlock.dart';
import 'package:realunit_wallet/setup/di.dart';
import 'package:realunit_wallet/setup/routing/pin_route_guard.dart';
import 'package:realunit_wallet/setup/routing/routes/app_routes.dart';
import 'package:realunit_wallet/setup/routing/routes/settings_routes.dart';
import 'package:realunit_wallet/setup/startup/wallet_wipe.dart';
import 'package:realunit_wallet/styles/colors.dart';
import 'package:realunit_wallet/styles/icons.dart';

// The Settings Network row exists only while insider network options are on.
bool showSettingsNetworkRow({required bool networkOptionsEnabled}) =>
    networkOptionsEnabled;

// A stored balance does not hide this row. Only a software wallet that is the
// only listed one can get a BitBox beside it (`WalletService.addBitboxWallet`),
// so a paired, a BitBox or a debug wallet never sees it, and neither does a
// wallet beside a software row an older app version left on the device.
bool showHardwareWalletRow({
  required bool softwareCurrent,
  required bool onlyWallet,
}) => softwareCurrent && onlyWallet;

class SettingsPage extends StatelessWidget {
  final Duration unavailablePollInterval;

  /// Mounts the rows of the BitBox beside the software wallet
  /// ('Hardware-Wallet', 'Guthaben verschieben'). The router never sets it:
  /// the entries stay hidden in every build until a later change reads the
  /// switch `AppFeature.hardwareWallet` once every build passes its feature
  /// environment (CONTRIBUTING.md, *Deviations*). Only tests of the hidden
  /// rows set it today.
  final bool hardwareWalletEntries;

  const SettingsPage({
    super.key,
    this.unavailablePollInterval = const Duration(seconds: 15),
    this.hardwareWalletEntries = false,
  });

  static void _showDeleteFailed(BuildContext context) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(S.of(context).settingsDeleteWalletFailed)),
    );
  }

  static const _forwardIcon = Icon(
    Icons.arrow_forward_ios,
    size: 20,
    color: RealUnitColors.realUnitBlack,
  );

  @override
  Widget build(BuildContext context) => BlocProvider(
    create: (_) {
      final cubit = ReferralEligibilityCubit(getIt<RealUnitReferralService>());
      unawaited(cubit.load());
      return cubit;
    },
    child: ReferralEligibilityResumeReloader(
      unavailablePollInterval: unavailablePollInterval,
      child: Scaffold(
        appBar: AppBar(title: Text(S.of(context).settings)),
        body: SingleChildScrollView(
          child: Column(
            children: [
              BlocBuilder<SettingsBloc, SettingsState>(
                bloc: getIt<SettingsBloc>(),
                builder: (context, state) =>
                    BlocBuilder<ReferralEligibilityCubit, ReferralEligibilityState>(
                      builder: (context, eligibility) {
                        // The stored wallets are read again whenever another
                        // wallet opens, e.g. after one of two was deleted here,
                        // and when this page is back on top, e.g. after a
                        // pairing the user left once the BitBox was stored.
                        if (hardwareWalletEntries) {
                          context.select<HomeBloc, AWallet?>((bloc) => bloc.state.openWallet);
                          ModalRoute.isCurrentOf(context);
                        }
                        return FutureBuilder<_HardwareWalletFlags>(
                        // Hidden entries read no wallet list at all.
                        future: hardwareWalletEntries
                            ? _loadHardwareWalletFlags(
                                walletService: getIt<WalletService>(),
                              )
                            : null,
                        builder: (context, snapshot) {
                          // Without readable flags both hardware wallet rows
                          // stay hidden; the other settings stay usable.
                          final flags = snapshot.hasError ? null : snapshot.data;
                          final softwareCurrent =
                              context.watch<HomeBloc>().state.openWallet?.walletType ==
                              WalletType.software;
                          return SettingsSections(
                        settings: [
                          SettingOption(
                            title: S.of(context).settingsLanguages,
                            leading: const LanguagesIcon(size: 24),
                            trailing: _forwardIcon,
                            selectedOption: state.language.name,
                            onTap: () => context.pushNamed(SettingsRoutes.languages),
                          ),
                          SettingOption(
                            title: S.of(context).settingsCurrency,
                            leading: const CurrencyIcon(size: 24),
                            trailing: _forwardIcon,
                            selectedOption: state.currency.code,
                            onTap: () => context.pushNamed(SettingsRoutes.currencies),
                          ),
                          if (showSettingsNetworkRow(
                            networkOptionsEnabled: state.networkOptionsEnabled,
                          ))
                            SettingOption(
                              title: S.of(context).settingsNetwork,
                              leading: const NodesIcon(size: 24),
                              trailing: _forwardIcon,
                              selectedOption: state.networkMode.localizedName(
                                context,
                              ),
                              onTap: () => context.pushNamed(SettingsRoutes.network),
                            ),
                          SettingOption(
                            title: S.of(context).settingsTaxReport,
                            leading: const DocumentReportIcon(size: 24),
                            trailing: _forwardIcon,
                            onTap: () => context.pushNamed(SettingsRoutes.taxReport),
                          ),
                          if (eligibility is ReferralEligibilityLoaded &&
                              eligibility.eligible &&
                              state.walletFeatureReferral)
                            SettingOption(
                              title: S.of(context).referrals,
                              subtitle: S.of(context).referralsSubtitle,
                              leading: const ExcludeSemantics(
                                child: Icon(
                                  Icons.card_giftcard_outlined,
                                  size: 24,
                                  color: RealUnitColors.realUnitBlue,
                                ),
                              ),
                              trailing: _forwardIcon,
                              onTap: () => context.pushNamed(SettingsRoutes.referral),
                            ),
                          SettingOption(
                            title: S.of(context).userData,
                            leading: const UserCircleIcon(size: 24),
                            trailing: _forwardIcon,
                            onTap: () => context.pushNamed(SettingsRoutes.userData),
                          ),
                          SettingOption(
                            title: S.of(context).legalDocuments,
                            leading: const Icon(
                              Icons.description_rounded,
                              size: 24,
                              color: RealUnitColors.realUnitBlue,
                            ),
                            trailing: _forwardIcon,
                            onTap: () => context.pushNamed(SettingsRoutes.legalDocuments),
                          ),
                          SettingOption(
                            title: S.of(context).walletConnectConnect,
                            leading: const Icon(
                              Icons.qr_code_scanner_rounded,
                              size: 24,
                              color: RealUnitColors.realUnitBlue,
                            ),
                            trailing: _forwardIcon,
                            onTap: () => context.pushNamed(AppRoutes.walletConnectScan),
                          ),
                          SettingOption(
                            title: S.of(context).contact,
                            leading: const Icon(
                              Icons.info_rounded,
                              color: RealUnitColors.realUnitBlue,
                            ),
                            trailing: _forwardIcon,
                            onTap: () => context.pushNamed(SettingsRoutes.contact),
                          ),
                          SettingOption(
                            title: S.of(context).settingsSecurity,
                            leading: const Icon(
                              Icons.shield_outlined,
                              size: 24,
                              color: RealUnitColors.realUnitBlue,
                            ),
                            trailing: _forwardIcon,
                            onTap: () => context.pushNamed(SettingsRoutes.security),
                          ),
                          SettingOption(
                            title: S.of(context).walletAddress,
                            leading: const RealUnitIcon(size: 24),
                            trailing: _forwardIcon,
                            onTap: () => context.pushNamed(SettingsRoutes.walletAddress),
                          ),
                          if (flags != null &&
                              showHardwareWalletRow(
                                softwareCurrent: softwareCurrent,
                                onlyWallet: flags.onlyWallet,
                              ))
                            SettingOption(
                              title: S.of(context).settingsHardwareWallet,
                              leading: const Icon(
                                Icons.developer_board_outlined,
                                size: 24,
                                color: RealUnitColors.realUnitBlue,
                              ),
                              trailing: _forwardIcon,
                              onTap: () => context.pushNamed(
                                SettingsRoutes.hardwareWalletIntro,
                              ),
                            ),
                          if (flags != null && flags.pair)
                            SettingOption(
                              title: S.of(context).settingsMoveBalance,
                              leading: const Icon(
                                Icons.swap_horiz,
                                size: 24,
                                color: RealUnitColors.realUnitBlue,
                              ),
                              trailing: _forwardIcon,
                              onTap: () => context.pushNamed(SettingsRoutes.moveBalance),
                            ),
                          if (state.insiderFeaturesUnlocked)
                            SettingOption(
                              title: S.of(context).settingsInsiderFeatures,
                              leading: const Icon(
                                Icons.science_outlined,
                                size: 24,
                                color: RealUnitColors.realUnitBlue,
                              ),
                              trailing: _forwardIcon,
                              onTap: () => context.pushNamed(SettingsRoutes.insider),
                            ),
                          if (context.read<HomeBloc>().state.openWallet?.walletType ==
                              WalletType.software)
                            SettingOption(
                              title: S.of(context).settingsWalletBackup,
                              leading: const KeySolidIcon(size: 24),
                              trailing: _forwardIcon,
                              onTap: () => pushAfterFreshPin(
                                context,
                                routeName: SettingsRoutes.seed,
                                description: S.of(context).pinVerifySeedDescription,
                              ),
                            ),
                        ],
                          );
                        },
                        );
                      },
                    ),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 20),
                child: Divider(color: RealUnitColors.neutral200),
              ),
              SettingsSections(
                settings: [
                  SettingOption(
                    title: S.of(context).settingsDeleteWallet,
                    leading: const XCircleIcon(size: 24),
                    onTap: () async {
                      // With two wallets only the one that is open now may go.
                      final confirmedId = hardwareWalletEntries
                          ? context.read<HomeBloc>().state.openWallet?.id
                          : null;
                      final bool? isLogout = await showModalBottomSheet(
                        context: context,
                        isScrollControlled: true,
                        builder: (_) => const SettingsConfirmLogoutWalletSheet(),
                      );
                      if (isLogout ?? false) {
                        await Future<void>.delayed(const Duration(milliseconds: 300));
                        // Only with the hidden entries, and only with a BitBox
                        // kept beside the software wallet, does the current
                        // wallet go alone while the PIN keeps protecting the
                        // other one. Otherwise the delete is the one of the
                        // app before the feature, also with older rows left
                        // on the device.
                        final bool keepsOtherWallet;
                        try {
                          keepsOtherWallet =
                              hardwareWalletEntries &&
                              await getIt<WalletService>().hasOtherWallet();
                        } catch (_) {
                          // Without the stored rows nobody knows what a delete
                          // would take along: nothing is deleted.
                          if (context.mounted) _showDeleteFailed(context);
                          return;
                        }
                        if (hardwareWalletEntries) {
                          if (!context.mounted) return;
                          final home = context.read<HomeBloc>().state;
                          // A delete is still running, and it ends with the
                          // other wallet: a second one must not take that too.
                          if (home.isLoadingWallet) return;
                          if (home.openWallet?.id != confirmedId) {
                            _showDeleteFailed(context);
                            return;
                          }
                        }
                        if (keepsOtherWallet) {
                          if (!context.mounted) return;
                          final deleted = Completer<void>();
                          context.read<HomeBloc>().add(
                            DeleteCurrentWalletEvent(
                              hardwareWalletEntries: hardwareWalletEntries,
                              walletId: confirmedId,
                              completer: deleted,
                            ),
                          );
                          try {
                            await deleted.future;
                          } catch (_) {
                            if (context.mounted) _showDeleteFailed(context);
                          }
                          return;
                        }
                        if (context.mounted) {
                          await getIt<WalletWipeService>().wipe(
                            hardwareWalletEntries: hardwareWalletEntries,
                          );
                        }
                        if (context.mounted) {
                          await context.read<PinAuthCubit>().reset();
                          if (context.mounted) {
                            context.read<HomeBloc>().add(
                              DeleteCurrentWalletEvent(
                                hardwareWalletEntries: hardwareWalletEntries,
                              ),
                            );
                          }
                        }
                      }
                    },
                  ),
                ],
              ),
              const SettingsVersionUnlock(releaseTag: releaseTag),
            ],
          ),
        ),
      ),
    ),
  );
}

class _HardwareWalletFlags {
  /// Exactly one listed wallet (`WalletService.listWallets`); a BitBox row that
  /// was never paired is not listed.
  final bool onlyWallet;

  /// The software wallet and the BitBox paired beside it, the same rule as
  /// `WalletService.hasOtherWallet`.
  final bool pair;

  const _HardwareWalletFlags({required this.onlyWallet, required this.pair});
}

Future<_HardwareWalletFlags> _loadHardwareWalletFlags({
  required WalletService walletService,
}) async {
  final wallets = await walletService.listWallets();
  final types = {for (final wallet in wallets) wallet.walletType};
  return _HardwareWalletFlags(
    onlyWallet: wallets.length == 1,
    pair:
        wallets.length == 2 &&
        types.containsAll(const {WalletType.software, WalletType.bitbox}),
  );
}
