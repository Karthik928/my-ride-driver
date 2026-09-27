import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../constants/app_colors.dart';
import '../constants/app_routes.dart';
import '../core/api_exception.dart';
import '../services/api_service.dart';
import '../services/fcm_service.dart';
import '../services/storage_service.dart';

class OtpScreen extends StatefulWidget {
  const OtpScreen({super.key});

  @override
  State<OtpScreen> createState() => _OtpScreenState();
}

class _OtpScreenState extends State<OtpScreen> {
  static const int _otpLength = 4;

  late final List<TextEditingController> otpControllers;
  late final List<FocusNode> otpFocusNodes;

  final ApiService apiService = ApiService();
  bool isLoading = false;
  bool isResending = false;

  // ── Timer state ──────────────────────────────────────────
  static const int _timerSeconds = 60; // change to 30 or 45 if preferred
  int _secondsLeft = _timerSeconds;
  Timer? _timer;

  final TapGestureRecognizer _resendRecognizer = TapGestureRecognizer();

  String? _displayedOtp;
  bool _isOtpUpdating = false;

  @override
  void initState() {
    super.initState();
    otpControllers = List.generate(_otpLength, (_) => TextEditingController());
    otpFocusNodes = List.generate(_otpLength, (_) => FocusNode());
    _startTimer();
  }

  @override
  void dispose() {
    _timer?.cancel();
    for (final c in otpControllers) {
      c.dispose();
    }
    for (final f in otpFocusNodes) {
      f.dispose();
    }
    _resendRecognizer.dispose();
    super.dispose();
  }

  void _startTimer() {
    _timer?.cancel();
    _secondsLeft = _timerSeconds;
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (_secondsLeft <= 0) {
        t.cancel();
        return;
      }
      if (!mounted) {
        t.cancel();
        return;
      }
      setState(() => _secondsLeft--);
    });
  }

  bool get _canResend => _secondsLeft == 0 && !isResending;

  String get _formattedTimer {
    final minutes = (_secondsLeft ~/ 60).toString().padLeft(2, '0');
    final seconds = (_secondsLeft % 60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  // ── Resend OTP ───────────────────────────────────────────
  Future<void> _resendOtp(String phone) async {
    if (!_canResend || phone.isEmpty) return;

    setState(() => isResending = true);

    try {
      final newOtp = await apiService.sendDriverOtp(phone);

      // Clear existing OTP boxes
      for (final c in otpControllers) {
        c.clear();
      }
      if (!mounted) return;

      otpFocusNodes[0].requestFocus();
      _startTimer();
      setState(() => _displayedOtp = newOtp);

      _showMessage('OTP resent successfully');
    } on ApiException catch (e) {
      _showMessage(e.message);
    } catch (e) {
      _showMessage('Failed to resend OTP. Please try again.');
    } finally {
      if (mounted) setState(() => isResending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final args = ModalRoute.of(context)?.settings.arguments as Map?;
    final phone = args?['phone']?.toString() ?? '';
    final otp = _displayedOtp ?? args?['otp']?.toString();

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.dark,
        statusBarBrightness: Brightness.light,
      ),
      child: Scaffold(
        backgroundColor: AppColors.white,
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              return SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 28),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: constraints.maxHeight),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(height: constraints.maxHeight * .1),

                      Center(
                        child: Image.asset(
                          'assets/icons/car_big.png',
                          width: 118,
                          height: 134,
                          fit: BoxFit.contain,
                        ),
                      ),

                      const SizedBox(height: 46),

                      const Text(
                        'Verify with OTP sent to',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: AppColors.dark,
                          fontSize: 21,
                          fontWeight: FontWeight.w700,
                        ),
                      ),

                      const SizedBox(height: 8),

                      Text(
                        phone.isEmpty ? 'your mobile number' : '+91 $phone',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: AppColors.muted,
                          fontSize: 15,
                          fontWeight: FontWeight.w400,
                        ),
                      ),

                      const SizedBox(height: 28),

                      _buildOtpBoxes(),

                      // Dev helper: the OTP returned by the API, debug builds only.
                      //if (kDebugMode && otp != null && otp.isNotEmpty) ...[
                      const SizedBox(height: 18),
                      if (otp != null && otp.isNotEmpty) ...[
                        Center(child: _buildDebugOtpChip(otp)),
                      ],

                      // ],
                      const SizedBox(height: 26),

                      _buildVerifyButton(phone),

                      const SizedBox(height: 16),

                      _buildResendRow(phone),

                      const SizedBox(height: 32),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  // ── OTP boxes ──────────────────────────────────────────────
  Widget _buildOtpBoxes() {
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 14.0;
        // Keep the 56pt boxes from the design, shrinking only on very
        // narrow screens so the row can never overflow horizontally.
        final boxWidth =
            ((constraints.maxWidth - gap * (_otpLength - 1)) / _otpLength)
                .clamp(40.0, 56.0);

        return Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: List.generate(
            _otpLength,
            (index) => _buildOtpBox(index, boxWidth, gap),
          ),
        );
      },
    );
  }

  Widget _buildOtpBox(int index, double width, double gap) {
    return Padding(
      padding: EdgeInsets.only(right: index == _otpLength - 1 ? 0 : gap),
      child: SizedBox(
        width: width,
        height: 56,
        child: TextField(
          controller: otpControllers[index],
          focusNode: otpFocusNodes[index],
          textAlign: TextAlign.center,
          keyboardType: TextInputType.number,
          textInputAction: index == _otpLength - 1
              ? TextInputAction.done
              : TextInputAction.next,
          cursorColor: AppColors.dark,
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(_otpLength),
          ],
          onChanged: (value) => _onOtpChanged(index, value),
          style: const TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w700,
            color: AppColors.dark,
          ),
          decoration: InputDecoration(
            counterText: '',
            contentPadding: EdgeInsets.zero,
            filled: true,
            fillColor: AppColors.white,
            border: _otpBorder(AppColors.line),
            enabledBorder: _otpBorder(AppColors.line),
            focusedBorder: _otpBorder(AppColors.primary, width: 1.6),
          ),
        ),
      ),
    );
  }

  OutlineInputBorder _otpBorder(Color color, {double width = 1.2}) {
    return OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide(color: color, width: width),
    );
  }

  Widget _buildDebugOtpChip(String otp) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.primaryLight,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.primary.withValues(alpha: .35)),
      ),
      child: Text(
        'OTP: $otp',
        style: const TextStyle(
          color: AppColors.primaryDark,
          fontWeight: FontWeight.w700,
          fontSize: 14,
        ),
      ),
    );
  }

  // ── Verify button ──────────────────────────────────────────
  Widget _buildVerifyButton(String phone) {
    return SizedBox(
      height: 58,
      child: ElevatedButton(
        onPressed: isLoading ? null : () => _verifyOtp(phone),
        style: ElevatedButton.styleFrom(
          backgroundColor: AppColors.primary,
          foregroundColor: AppColors.onPrimary,
          disabledBackgroundColor: AppColors.primary.withValues(alpha: .55),
          disabledForegroundColor: AppColors.onPrimary.withValues(alpha: .6),
          elevation: 0,
          shadowColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        child: isLoading
            ? const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                  strokeWidth: 2.5,
                  color: AppColors.onPrimary,
                ),
              )
            : const Text(
                'Verify OTP',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: AppColors.onPrimary,
                ),
              ),
      ),
    );
  }

  // ── Resend row ─────────────────────────────────────────────
  Widget _buildResendRow(String phone) {
    const labelStyle = TextStyle(
      fontSize: 14,
      fontWeight: FontWeight.w600,
      color: AppColors.dark,
    );
    const actionStyle = TextStyle(
      fontSize: 14,
      fontWeight: FontWeight.w600,
      color: AppColors.primary,
    );

    if (isResending) {
      return const Center(
        child: SizedBox(
          height: 18,
          width: 18,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: AppColors.primary,
          ),
        ),
      );
    }

    // Text.rich (rather than a Row) so the line wraps instead of
    // overflowing on narrow screens or at larger text scales.
    return Text.rich(
      TextSpan(
        style: labelStyle,
        children: [
          const TextSpan(text: 'Didn’t receive the OTP? '),
          if (_secondsLeft > 0)
            TextSpan(text: 'Resend in $_formattedTimer', style: actionStyle)
          else
            TextSpan(
              text: 'Resend OTP',
              style: actionStyle,
              recognizer: _resendRecognizer..onTap = () => _resendOtp(phone),
            ),
        ],
      ),
      textAlign: TextAlign.center,
    );
  }

  void _onOtpChanged(int index, String value) {
    if (_isOtpUpdating) return;

    // FULL OTP PASTE
    if (value.length > 1) {
      _isOtpUpdating = true;

      final digits = value.replaceAll(RegExp(r'\D'), '').split('');

      for (int i = 0; i < otpControllers.length; i++) {
        otpControllers[i].text = i < digits.length ? digits[i] : '';
      }

      _isOtpUpdating = false;

      if (digits.length >= _otpLength) {
        otpFocusNodes[index].unfocus();
      } else {
        otpFocusNodes[digits.length].requestFocus();
      }

      return;
    }

    // NORMAL ENTER
    if (value.isNotEmpty) {
      if (index < otpFocusNodes.length - 1) {
        otpFocusNodes[index + 1].requestFocus();
      } else {
        otpFocusNodes[index].unfocus();
      }

      return;
    }

    if (value.isEmpty) {
      if (index > 0) {
        otpFocusNodes[index - 1].requestFocus();

        otpControllers[index - 1].selection = TextSelection.collapsed(
          offset: otpControllers[index - 1].text.length,
        );
      }
    }
  }

  /// This device's FCM token, sent with the login so the backend can push
  /// ride offers here. Awaited, not just read: right after a logout the cached
  /// token is gone until Firebase issues a new one.
  ///
  /// Null when Firebase can't provide one (it never started, no Play Services,
  /// offline). The driver then signs in without push rather than not at all.
  Future<String?> _deviceFcmToken() async {
    try {
      return await FCMService.instance.currentToken();
    } catch (error) {
      debugPrint('[Auth] FCM token unavailable, signing in without it: $error');
      return null;
    }
  }

  Future<void> _verifyOtp(String phone) async {
    final otp = otpControllers.map((c) => c.text).join();

    if (phone.isEmpty || otp.length != _otpLength) {
      _showMessage('Enter the $_otpLength digit OTP');
      return;
    }

    FocusScope.of(context).unfocus();
    setState(() => isLoading = true);

    try {
      final result = await apiService.verifyOtp(
        phone: phone,
        otp: otp,
        fcmToken: await _deviceFcmToken(),
      );

      if (!mounted) return;

      if (result.token.isNotEmpty) {
        ApiService.authToken = result.token;
        try {
          await StorageService.saveAuthToken(result.token);
        } catch (error) {
          debugPrint('Failed to save auth token: $error');
        }
      }

      final isProfileComplete =
          (result.user['isProfileComplete'] == true) || false;
      try {
        await StorageService.saveIsProfileComplete(isProfileComplete);
        await StorageService.saveUser(result.user);
        if (result.driver != null) {
          final dstatus =
              result.driver?['status']?.toString().toUpperCase() ?? '';
          await StorageService.saveDriverStatus(dstatus);
        } else {
          await StorageService.removeDriverStatus();
        }
      } catch (error) {
        debugPrint('Failed to save profile state: $error');
      }

      if (result.driver != null) {
        final dstatus =
            result.driver?['status']?.toString().toUpperCase() ?? '';
        if (dstatus == 'APPROVED') {
          // An approved driver has finished onboarding by definition — record
          // both flags so the next app launch lands on the dashboard even if
          // the login response omits `isProfileComplete`.
          await StorageService.saveIsLoggedIn(true);
          await StorageService.saveIsProfileComplete(true);
          if (!mounted) return;
          Navigator.pushReplacementNamed(
            context,
            AppRoutes.dashboard,
            arguments: {'token': result.token},
          );
          return;
        }

        await StorageService.saveIsLoggedIn(false);
        if (!mounted) return;
        Navigator.pushReplacementNamed(
          context,
          AppRoutes.verificationPending,
          arguments: {'token': result.token},
        );
        return;
      }

      if (result.isNewUser) {
        await StorageService.saveIsLoggedIn(false);
        if (!mounted) return;
        Navigator.pushReplacementNamed(
          context,
          AppRoutes.profileBasic,
          arguments: {'phone': phone, 'token': result.token},
        );
        return;
      }

      if (!isProfileComplete) {
        await StorageService.saveIsLoggedIn(false);
        if (!mounted) return;
        Navigator.pushReplacementNamed(
          context,
          AppRoutes.profileBasic,
          arguments: {'phone': phone, 'token': result.token},
        );
        return;
      }

      await StorageService.saveIsLoggedIn(true);
      if (!mounted) return;
      Navigator.pushReplacementNamed(
        context,
        AppRoutes.dashboard,
        arguments: {'token': result.token},
      );
    } on ApiException catch (error) {
      _showMessage(error.message);
    } catch (error) {
      _showMessage('Unable to verify OTP: $error');
    } finally {
      if (mounted) setState(() => isLoading = false);
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }
}
