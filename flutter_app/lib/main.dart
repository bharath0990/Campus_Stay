import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'services/app_update_service.dart';
import 'services/services.dart';
import 'views/splash_screen.dart';

const String _kAppEnv = String.fromEnvironment('APP_ENV', defaultValue: 'production');
const String _kSupabaseUrl = String.fromEnvironment(
  'SUPABASE_URL',
  defaultValue: 'https://qynghqgbitcbczvfervg.supabase.co',
);
const String _kSupabaseAnonKey = String.fromEnvironment(
  'SUPABASE_ANON_KEY',
  defaultValue:
      'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InF5bmdocWdiaXRjYmN6dmZlcnZnIiwicm9sZSI6ImFub24iLCJpYXQiOjE3ODA1ODQwMjQsImV4cCI6MjA5NjE2MDAyNH0.Bu5Zb5a9y2_mUfTB9TaPW1_fgPRce4VzLPgwWjucwJg',
);

bool shouldAllowSupabaseInit({
  required String appEnv,
  required String supabaseUrl,
  required String anonKey,
}) {
  if (supabaseUrl.trim().isEmpty || anonKey.trim().isEmpty) {
    return false;
  }
  final normalizedEnv = appEnv.trim().toLowerCase();
  if (normalizedEnv != 'production' &&
      supabaseUrl.toLowerCase().contains('qynghqgbitcbczvfervg')) {
    // Fail closed if non-production build targets the production Supabase project.
    return false;
  }
  return true;
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  bool supabaseRunning = true;
  if (!shouldAllowSupabaseInit(
    appEnv: _kAppEnv,
    supabaseUrl: _kSupabaseUrl,
    anonKey: _kSupabaseAnonKey,
  )) {
    supabaseRunning = false;
    debugPrint('Blocked non-production APP_ENV=$_kAppEnv from initializing production Supabase.');
  } else {
    try {
      await Supabase.initialize(
        url: _kSupabaseUrl,
        publishableKey: _kSupabaseAnonKey,
      );
    } catch (e) {
      supabaseRunning = false;
      debugPrint('Supabase Client initialization error. Developing in Mock Repositories.');
    }
  }

  runApp(CampusStayApp(supabaseRunning: supabaseRunning));
}

class CampusStayApp extends StatelessWidget {
  final bool supabaseRunning;
  final AuthService? authService;
  final SupabaseService? supabaseService;
  final ChatService? chatService;
  final PaymentService? paymentService;
  final GoogleMapsService? googleMapsService;
  final AadhaarVerificationService? aadhaarVerificationService;
  final BankPaymentService? bankPaymentService;
  final EmailService? emailService;
  final AppUpdateService? appUpdateService;

  const CampusStayApp({
    super.key,
    this.supabaseRunning = true,
    this.authService,
    this.supabaseService,
    this.chatService,
    this.paymentService,
    this.googleMapsService,
    this.aadhaarVerificationService,
    this.bankPaymentService,
    this.emailService,
    this.appUpdateService,
  });

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        Provider<AuthService>(create: (_) => authService ?? AuthService()),
        Provider<SupabaseService>(create: (_) => supabaseService ?? SupabaseService()),
        Provider<ChatService>(create: (_) => chatService ?? ChatService()),
        Provider<PaymentService>(create: (_) => paymentService ?? PaymentService()),
        Provider<GoogleMapsService>(create: (_) => googleMapsService ?? GoogleMapsService()),
        Provider<AadhaarVerificationService>(create: (_) => aadhaarVerificationService ?? AadhaarVerificationService()),
        Provider<BankPaymentService>(create: (_) => bankPaymentService ?? BankPaymentService()),
        Provider<EmailService>(create: (_) => emailService ?? EmailService()),
        Provider<AppUpdateService>(create: (_) => appUpdateService ?? AppUpdateService()),
        Provider<bool>.value(value: supabaseRunning),
      ],
      child: MaterialApp(
        title: 'CampusStay',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          useMaterial3: true,
          splashFactory: InkRipple.splashFactory,
          brightness: Brightness.light,
          scaffoldBackgroundColor: const Color(0xFFFAFAFA),
          primaryColor: const Color(0xFFD32F2F),
          colorScheme: ColorScheme.fromSeed(
            seedColor: const Color(0xFFD32F2F),
            brightness: Brightness.light,
            primary: const Color(0xFFD32F2F),
            secondary: const Color(0xFFE53935),
            onPrimary: Colors.white,
            surface: const Color(0xFFFAFAFA),
          ),
          fontFamily: 'Outfit',
          appBarTheme: const AppBarTheme(
            backgroundColor: Colors.white,
            foregroundColor: Color(0xFFD32F2F),
            elevation: 0,
          ),
          cardTheme: CardThemeData(
            color: Colors.white,
            elevation: 2,
            shape: RoundedRectangleBorder(
              side: const BorderSide(color: Color(0xFFEEEEEE)),
              borderRadius: BorderRadius.circular(16),
            ),
          ),
        ),
        themeMode: ThemeMode.light,
        home: const SplashScreen(),
      ),
    );
  }
}
