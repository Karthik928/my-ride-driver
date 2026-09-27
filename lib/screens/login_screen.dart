import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../constants/app_colors.dart';
import '../constants/app_routes.dart';
import '../core/api_exception.dart';
import '../services/api_service.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final TextEditingController phoneController = TextEditingController();
  final ApiService apiService = ApiService();
  bool isLoading = false;

  @override
  void dispose() {
    phoneController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.dark,
        statusBarBrightness: Brightness.light,
      ),
      child: Scaffold(
        resizeToAvoidBottomInset: true,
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
                      SizedBox(height: constraints.maxHeight * .12),

                      Center(
                        child: Image.asset(
                          'assets/icons/car_big.png',
                          width: 132,
                          height: 150,
                          fit: BoxFit.contain,
                        ),
                      ),

                      const SizedBox(height: 42),

                      const Text(
                        'Welcome to MyRide',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: AppColors.dark,
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                        ),
                      ),

                      const SizedBox(height: 10),

                      const Text(
                        'Enter your mobile number\nto continue',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: AppColors.muted,
                          fontSize: 15,
                          fontWeight: FontWeight.w400,
                          height: 1.45,
                        ),
                      ),

                      const SizedBox(height: 40),

                      _buildPhoneField(),

                      const SizedBox(height: 20),

                      _buildSendOtpButton(),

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

  Widget _buildPhoneField() {
    return SizedBox(
      height: 58,
      child: TextField(
        controller: phoneController,
        keyboardType: TextInputType.phone,
        textInputAction: TextInputAction.done,
        maxLength: 10,
        inputFormatters: [
          FilteringTextInputFormatter.digitsOnly,
          LengthLimitingTextInputFormatter(10),
        ],
        onSubmitted: (_) {
          if (!isLoading) _sendOtp();
        },
        style: const TextStyle(
          color: AppColors.dark,
          fontSize: 16,
          fontWeight: FontWeight.w600,
        ),
        decoration: InputDecoration(
          counterText: '',
          hintText: 'Enter your mobile number',
          hintStyle: const TextStyle(
            color: AppColors.hint,
            fontSize: 15,
            fontWeight: FontWeight.w400,
          ),
          prefixIcon: const Padding(
            padding: EdgeInsets.only(left: 18, right: 12),
            child: Icon(Icons.phone, color: AppColors.dark, size: 21),
          ),
          prefixIconConstraints: const BoxConstraints(
            minWidth: 0,
            minHeight: 0,
          ),
          contentPadding: const EdgeInsets.symmetric(vertical: 0),
          filled: true,
          fillColor: AppColors.white,
          border: _outlineBorder(AppColors.line),
          enabledBorder: _outlineBorder(AppColors.line),
          focusedBorder: _outlineBorder(AppColors.primary, width: 1.6),
        ),
      ),
    );
  }

  Widget _buildSendOtpButton() {
    return SizedBox(
      height: 58,
      child: ElevatedButton(
        onPressed: isLoading ? null : _sendOtp,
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
                height: 22,
                width: 22,
                child: CircularProgressIndicator(
                  strokeWidth: 2.5,
                  color: AppColors.onPrimary,
                ),
              )
            : const Text(
                'Send OTP',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: AppColors.onPrimary,
                ),
              ),
      ),
    );
  }

  OutlineInputBorder _outlineBorder(Color color, {double width = 1.2}) {
    return OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: color, width: width),
    );
  }

  Future<void> _sendOtp() async {
    final phone = phoneController.text.trim();

    if (phone.length != 10) {
      _showMessage('Enter a valid 10 digit mobile number');
      return;
    }

    FocusScope.of(context).unfocus();
    setState(() => isLoading = true);

    try {
      debugPrint('=== SEND OTP DEBUG ===');
      debugPrint('Phone: $phone');

      final otp = await apiService.sendDriverOtp(phone);

      debugPrint('OTP received: $otp');

      if (!mounted) return;

      Navigator.pushNamed(
        context,
        AppRoutes.otp,
        arguments: {'phone': phone, 'otp': otp},
      );
    } on ApiException catch (error) {
      debugPrint('ApiException: ${error.message}');
      _showMessage(error.message);
    } catch (error, stackTrace) {
      debugPrint('=== RAW ERROR ===');
      debugPrint('Type: ${error.runtimeType}');
      debugPrint('Error: $error');
      debugPrint('StackTrace: $stackTrace');

      final message = error.toString();

      if (message.contains('SocketException')) {
        _showMessage('Socket error: $message');
      } else if (message.contains('Connection refused')) {
        _showMessage('Connection refused — server may be down on port 5007');
      } else if (message.contains('Connection timed out') ||
          message.contains('timed out')) {
        _showMessage(
          'Timed out — firewall/security group may be blocking port 5007',
        );
      } else if (message.contains('Network is unreachable')) {
        _showMessage('Network unreachable — check WiFi connection');
      } else if (message.contains('HandshakeException')) {
        _showMessage('SSL error — server is HTTP but app may be forcing HTTPS');
      } else {
        _showMessage('Unknown error [${error.runtimeType}]: $message');
      }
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
