import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:gal/gal.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await Firebase.initializeApp();
  } catch (e) {
    debugPrint('Firebase initialization notice: $e');
  }
  await AuthStore.instance.init();
  runApp(const SignatureMakerApp());
}

// ==========================================
// 1. AUTHENTICATION & USER SESSION MANAGER
// ==========================================
class UserAccount {
  final String name;
  final String email;
  final String password;

  UserAccount({
    required this.name,
    required this.email,
    required this.password,
  });
}

class AuthStore extends ChangeNotifier {
  static final AuthStore instance = AuthStore._();
  AuthStore._();

  static const String _storageKey = 'registered_users_v1';

  UserAccount? _currentUser;

  final List<UserAccount> _defaultUsers = [
    UserAccount(
      name: 'Siraj Ahmad',
      email: 'sirajahmad546@gmail.com',
      password: '123',
    ),
    UserAccount(
      name: 'Muhammad Anas Raza',
      email: 'muhammadanasraza@gmail.com',
      password: '123',
    ),
    UserAccount(
      name: 'Hassan Mehmood',
      email: 'Mahmoodrai826@gmail.com',
      password: '1234',
    ),
  ];

  final List<UserAccount> _registeredUsers = [];

  UserAccount? get currentUser => _currentUser;
  bool get isLoggedIn => _currentUser != null;
  bool _isDarkMode = false;
  bool get isDarkMode => _isDarkMode;
  String? _securityPin;
  String? get securityPin => _securityPin;
  bool get hasPinProtection => _securityPin != null && _securityPin!.isNotEmpty;
  List<UserAccount> get registeredUsers => List.unmodifiable(_registeredUsers);

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    _isDarkMode = prefs.getBool('is_dark_mode') ?? false;
    _securityPin = prefs.getString('security_pin');
    final rawJson = prefs.getString(_storageKey);

    _registeredUsers
      ..clear()
      ..addAll(_defaultUsers);

    if (rawJson != null && rawJson.isNotEmpty) {
      try {
        final List<dynamic> decoded = jsonDecode(rawJson) as List<dynamic>;
        for (final item in decoded) {
          final map = item as Map<String, dynamic>;
          final email = (map['email'] as String? ?? '').trim().toLowerCase();
          final name = (map['name'] as String? ?? '').trim();
          final password = map['password'] as String? ?? '';
          if (email.isEmpty || name.isEmpty) continue;

          final existingIndex = _registeredUsers.indexWhere(
                (u) => u.email.toLowerCase() == email,
          );
          final account = UserAccount(name: name, email: email, password: password);
          if (existingIndex >= 0) {
            _registeredUsers[existingIndex] = account;
          } else {
            _registeredUsers.add(account);
          }
        }
      } catch (_) {
        // Corrupted local cache fallback to defaults
      }
    }

    await _saveToDisk();
    notifyListeners();
  }

  Future<void> _saveToDisk() async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = jsonEncode(
      _registeredUsers
          .map((u) => {
        'name': u.name,
        'email': u.email,
        'password': u.password,
      })
          .toList(),
    );
    await prefs.setString(_storageKey, encoded);
  }

  Future<void> toggleTheme(bool value) async {
    _isDarkMode = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('is_dark_mode', value);
    notifyListeners();
  }

  Future<void> setPin(String pin) async {
    _securityPin = pin;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('security_pin', pin);
    notifyListeners();
  }

  Future<void> removePin() async {
    _securityPin = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('security_pin');
    notifyListeners();
  }

  bool verifyPin(String pin) {
    return _securityPin == null || _securityPin!.isEmpty || _securityPin == pin;
  }

  String? register(String name, String email, String password) {
    if (name.trim().isEmpty || email.trim().isEmpty || password.trim().isEmpty) {
      return 'Please fill in all required fields!';
    }
    final normalizedEmail = email.trim().toLowerCase();
    if (_registeredUsers.any((u) => u.email.toLowerCase() == normalizedEmail)) {
      return 'An account with this email already exists!';
    }
    final newUser = UserAccount(
      name: name.trim(),
      email: normalizedEmail,
      password: password,
    );
    _registeredUsers.add(newUser);
    _currentUser = null;
    _saveToDisk();
    notifyListeners();
    return null;
  }

  String? login(String email, String password) {
    if (email.trim().isEmpty || password.trim().isEmpty) {
      return 'Please enter both email and password!';
    }
    final normalizedEmail = email.trim().toLowerCase();
    final matches = _registeredUsers.where(
          (u) => u.email.toLowerCase() == normalizedEmail && u.password == password,
    );

    if (matches.isEmpty) {
      return 'Invalid email or password!';
    }

    _currentUser = matches.first;
    notifyListeners();
    return null;
  }

  String? resetPassword(String email, String newPassword) {
    if (email.trim().isEmpty || newPassword.trim().isEmpty) {
      return 'Please fill in all fields!';
    }
    final normalizedEmail = email.trim().toLowerCase();
    final index = _registeredUsers.indexWhere(
          (u) => u.email.toLowerCase() == normalizedEmail,
    );
    if (index == -1) {
      return 'No registered account found with this email!';
    }
    final old = _registeredUsers[index];
    _registeredUsers[index] = UserAccount(
      name: old.name,
      email: old.email,
      password: newPassword,
    );
    _saveToDisk();
    notifyListeners();
    return null;
  }

  void logout() {
    _currentUser = null;
    notifyListeners();
  }
}

// ==========================================
// 2. SIGNATURE STORE MANAGER
// ==========================================
class SavedSignature {
  final String id;
  final String title;
  final String date;
  final String category;
  final Color color;
  final List<DrawnStroke> strokes;
  final String? galleryImageName;
  final Uint8List? pickedImageBytes;

  SavedSignature({
    required this.id,
    required this.title,
    required this.date,
    required this.category,
    required this.color,
    this.strokes = const [],
    this.galleryImageName,
    this.pickedImageBytes,
  });
}

class SignatureStore extends ChangeNotifier {
  static final SignatureStore instance = SignatureStore._();
  SignatureStore._();

  final List<SavedSignature> _signatures = [
    SavedSignature(
      id: '1',
      title: 'Official Executive Sign',
      date: 'Today, 10:24 AM',
      category: 'Official',
      color: const Color(0xFF4F46E5),
    ),
    SavedSignature(
      id: '5',
      title: 'Personal Contract Signature',
      date: 'Today, 2:30 PM',
      category: 'Personal',
      color: Colors.teal,
    ),
    SavedSignature(
      id: '2',
      title: 'Bank & Loan Contract',
      date: 'Yesterday, 3:15 PM',
      category: 'Official',
      color: const Color(0xFF0D9488),
    ),
    SavedSignature(
      id: '3',
      title: 'Gallery Picked Scan',
      date: '2 days ago',
      category: 'Personal',
      color: const Color(0xFFE11D48),
      galleryImageName: 'Signature_Scan_Transparent.png',
    ),
  ];

  List<SavedSignature> get signatures => List.unmodifiable(_signatures);

  Future<void> addSignature(
      String title,
      String category,
      Color color,
      List<DrawnStroke> strokes, {
        String? galleryImageName,
        Uint8List? pickedImageBytes,
      }) async {
    final newSig = SavedSignature(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      title: title.isEmpty ? 'Signature #${_signatures.length + 1}' : title,
      date: 'Just now',
      category: category,
      color: color,
      strokes: strokes,
      galleryImageName: galleryImageName,
      pickedImageBytes: pickedImageBytes,
    );
    _signatures.insert(0, newSig);
    notifyListeners();

    // Firebase Cloud Sync & Storage Save
    try {
      String? firestoreImageUrl;
      if (pickedImageBytes != null) {
        final ref = FirebaseStorage.instance.ref().child('signatures/${newSig.id}.png');
        await ref.putData(pickedImageBytes);
        firestoreImageUrl = await ref.getDownloadURL();
      }
      await FirebaseFirestore.instance.collection('signatures').doc(newSig.id).set({
        'id': newSig.id,
        'title': newSig.title,
        'category': newSig.category,
        'color': color.value,
        'date': newSig.date,
        'imageUrl': firestoreImageUrl,
        'createdAt': FieldValue.serverTimestamp(),
      });
    } catch (e) {
      debugPrint('Firebase Sync Info: $e');
    }
  }

  Future<void> deleteSignature(String id) async {
    _signatures.removeWhere((sig) => sig.id == id);
    notifyListeners();

    try {
      await FirebaseFirestore.instance.collection('signatures').doc(id).delete();
      await FirebaseStorage.instance.ref().child('signatures/$id.png').delete();
    } catch (e) {
      debugPrint('Firebase Delete Info: $e');
    }
  }
}

// ==========================================
// 3. MAIN APPLICATION & MATERIAL 3 THEME
// ==========================================
class SignatureMakerApp extends StatelessWidget {
  const SignatureMakerApp({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AuthStore.instance,
      builder: (context, _) {
        final isDark = AuthStore.instance.isDarkMode;
        return MaterialApp(
          title: 'Signature Maker Pro',
          debugShowCheckedModeBanner: false,
          themeMode: isDark ? ThemeMode.dark : ThemeMode.light,
          theme: ThemeData(
            useMaterial3: true,
            brightness: Brightness.light,
            primaryColor: const Color(0xFF4F46E5),
            colorScheme: ColorScheme.fromSeed(
              seedColor: const Color(0xFF4F46E5),
              primary: const Color(0xFF4F46E5),
              secondary: const Color(0xFFEC4899),
              tertiary: const Color(0xFF8B5CF6),
              surface: const Color(0xFFF8FAFC),
            ),
            scaffoldBackgroundColor: const Color(0xFFF1F5F9),
            fontFamily: 'sans-serif',
          ),
          darkTheme: ThemeData(
            useMaterial3: true,
            brightness: Brightness.dark,
            primaryColor: const Color(0xFF6366F1),
            colorScheme: ColorScheme.fromSeed(
              brightness: Brightness.dark,
              seedColor: const Color(0xFF6366F1),
              primary: const Color(0xFF6366F1),
              secondary: const Color(0xFFF43F5E),
              tertiary: const Color(0xFF9333EA),
              surface: const Color(0xFF1E293B),
            ),
            scaffoldBackgroundColor: const Color(0xFF0F172A),
            fontFamily: 'sans-serif',
          ),
          home: const SplashScreen(),
        );
      },
    );
  }
}

// ==========================================
// 4. SPLASH SCREEN (EXECUTIVE ENTRANCE & AMBIENT GLOW)
// ==========================================
class SplashScreen extends StatefulWidget {
  const SplashScreen({Key? key}) : super(key: key);

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with TickerProviderStateMixin {
  late final AnimationController _entranceController;
  late final AnimationController _glowController;
  late final Animation<double> _logoFade;
  late final Animation<double> _logoScale;
  late final Animation<double> _textFade;
  late final Animation<Offset> _textSlide;
  late final Animation<double> _buttonFade;
  late final Animation<double> _glowPulse;

  @override
  void initState() {
    super.initState();

    // One-time smooth entrance (never fades out or blinks)
    _entranceController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    )..forward();

    // Subtle ambient halo breathing on the emblem only
    _glowController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2400),
    )..repeat(reverse: true);

    _logoFade = CurvedAnimation(
      parent: _entranceController,
      curve: const Interval(0.0, 0.50, curve: Curves.easeOut),
    );
    _logoScale = Tween<double>(begin: 0.82, end: 1.0).animate(
      CurvedAnimation(
        parent: _entranceController,
        curve: const Interval(0.0, 0.55, curve: Curves.easeOutCubic),
      ),
    );

    _textFade = CurvedAnimation(
      parent: _entranceController,
      curve: const Interval(0.25, 0.75, curve: Curves.easeOut),
    );
    _textSlide = Tween<Offset>(
      begin: const Offset(0, 0.18),
      end: Offset.zero,
    ).animate(
      CurvedAnimation(
        parent: _entranceController,
        curve: const Interval(0.25, 0.75, curve: Curves.easeOutCubic),
      ),
    );

    _buttonFade = CurvedAnimation(
      parent: _entranceController,
      curve: const Interval(0.50, 1.0, curve: Curves.easeOut),
    );

    _glowPulse = Tween<double>(begin: 1.0, end: 1.08).animate(
      CurvedAnimation(parent: _glowController, curve: Curves.easeInOut),
    );
  }

  @override
  void dispose() {
    _entranceController.dispose();
    _glowController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            colors: [
              Color(0xFF0F172A), // Midnight Slate
              Color(0xFF1E1B4B), // Deep Executive Indigo
              Color(0xFF312E81), // Royal Indigo
            ],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
        ),
        child: Stack(
          children: [
            // Subtle executive ambient glow orbs
            Positioned(
              top: -90,
              right: -70,
              child: Container(
                width: 260,
                height: 260,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [
                      const Color(0xFF6366F1).withOpacity(0.26),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
            ),
            Positioned(
              bottom: -100,
              left: -80,
              child: Container(
                width: 280,
                height: 280,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [
                      const Color(0xFF0EA5E9).withOpacity(0.20),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
            ),

            SafeArea(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 28),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      // Emblem with subtle ambient pulse
                      FadeTransition(
                        opacity: _logoFade,
                        child: ScaleTransition(
                          scale: _logoScale,
                          child: AnimatedBuilder(
                            animation: _glowPulse,
                            builder: (context, child) {
                              return Stack(
                                alignment: Alignment.center,
                                children: [
                                  Transform.scale(
                                    scale: _glowPulse.value,
                                    child: Container(
                                      width: 142,
                                      height: 142,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: const Color(0xFF6366F1).withOpacity(0.18),
                                        border: Border.all(
                                          color: const Color(0xFF818CF8).withOpacity(0.35),
                                          width: 1.5,
                                        ),
                                      ),
                                    ),
                                  ),
                                  child!,
                                ],
                              );
                            },
                            child: Container(
                              padding: const EdgeInsets.all(26),
                              decoration: const BoxDecoration(
                                color: Colors.white,
                                shape: BoxShape.circle,
                                boxShadow: [
                                  BoxShadow(
                                    color: Color(0x55000000),
                                    blurRadius: 24,
                                    offset: Offset(0, 10),
                                  ),
                                ],
                              ),
                              child: const Icon(
                                Icons.draw_rounded,
                                size: 58,
                                color: Color(0xFF1E1B4B),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 32),

                      // Brand Title & Subtitle
                      FadeTransition(
                        opacity: _textFade,
                        child: SlideTransition(
                          position: _textSlide,
                          child: Column(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.white.withOpacity(0.08),
                                  borderRadius: BorderRadius.circular(20),
                                  border: Border.all(
                                    color: Colors.white.withOpacity(0.16),
                                  ),
                                ),
                                child: const Text(
                                  'DIGITAL SIGNATURE SUITE',
                                  style: TextStyle(
                                    color: Color(0xFFBAE6FD),
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 1.6,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 16),
                              const Text(
                                'Signature Maker Pro',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 31,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.4,
                                ),
                              ),
                              const SizedBox(height: 10),
                              Text(
                                'Fast • Encrypted • Export-Ready Signatures',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: Colors.white.withOpacity(0.75),
                                  fontSize: 14,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 52),

                      // Clean Solid CTA Button
                      FadeTransition(
                        opacity: _buttonFade,
                        child: SizedBox(
                          width: double.infinity,
                          height: 56,
                          child: ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.white,
                              foregroundColor: const Color(0xFF1E1B4B),
                              elevation: 8,
                              shadowColor: Colors.black45,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(16),
                              ),
                            ),
                            onPressed: () {
                              Navigator.pushReplacement(
                                context,
                                MaterialPageRoute(
                                  builder: (context) => const LoginScreen(),
                                ),
                              );
                            },
                            child: const Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  'Get Started',
                                  style: TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 0.3,
                                  ),
                                ),
                                SizedBox(width: 10),
                                Icon(Icons.arrow_forward_rounded, size: 20),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ==========================================
// 5. LOGIN SCREEN (BANKING APP SECURITY MODEL)
// ==========================================
class LoginScreen extends StatefulWidget {
  final String initialEmail;
  const LoginScreen({Key? key, this.initialEmail = 'sirajahmad546@gmail.com'}) : super(key: key);

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  late TextEditingController _emailController;
  final TextEditingController _passwordController = TextEditingController();
  bool _obscurePassword = true;

  @override
  void initState() {
    super.initState();
    _emailController = TextEditingController(text: widget.initialEmail);
  }

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  void _handleLogin() {
    final email = _emailController.text;
    final password = _passwordController.text;

    final error = AuthStore.instance.login(email, password);
    if (error != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error), backgroundColor: Colors.redAccent),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Access Granted! Welcome, ${AuthStore.instance.currentUser?.name}! 🔒'),
          backgroundColor: Colors.green.shade700,
        ),
      );
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (context) => const MainNavigationScreen()),
      );
    }
  }

  void _showForgotPasswordDialog() {
    final resetEmailController = TextEditingController(text: _emailController.text);
    final newPasswordController = TextEditingController();
    final otpController = TextEditingController(text: '7829');

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Row(
          children: [
            Icon(Icons.lock_reset_rounded, color: Color(0xFF4F46E5), size: 28),
            SizedBox(width: 10),
            Text('Reset Password'),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Registered Email Address', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
              const SizedBox(height: 6),
              TextField(
                controller: resetEmailController,
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.email_outlined),
                  hintText: 'Enter registered email',
                  filled: true,
                  fillColor: const Color(0xFFF8FAFC),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                ),
              ),
              const SizedBox(height: 12),
              const Text('Verification OTP Code (Auto-Sent)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
              const SizedBox(height: 6),
              TextField(
                controller: otpController,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.mark_email_read_outlined),
                  hintText: 'OTP Code',
                  filled: true,
                  fillColor: const Color(0xFFF8FAFC),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                ),
              ),
              const SizedBox(height: 12),
              const Text('New Password', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
              const SizedBox(height: 6),
              TextField(
                controller: newPasswordController,
                obscureText: true,
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.lock_outline_rounded),
                  hintText: 'Enter new password',
                  filled: true,
                  fillColor: const Color(0xFFF8FAFC),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF4F46E5),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            onPressed: () {
              final err = AuthStore.instance.resetPassword(
                resetEmailController.text,
                newPasswordController.text,
              );
              if (err != null) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(err), backgroundColor: Colors.redAccent),
                );
              } else {
                Navigator.pop(context);
                setState(() {
                  _emailController.text = resetEmailController.text;
                  _passwordController.text = newPasswordController.text;
                });
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Password updated successfully! Press Unlock to login.'),
                    backgroundColor: Colors.green,
                  ),
                );
              }
            },
            child: const Text('Update Password'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final registeredList = AuthStore.instance.registeredUsers;

    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            colors: [Color(0xFF4F46E5), Color(0xFF6366F1), Color(0xFFA855F7)],
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
          ),
        ),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24.0),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: Colors.white12,
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white24, width: 2),
                    ),
                    child: const Icon(Icons.shield_outlined, size: 54, color: Colors.white),
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    '🔒 Secure Bank Login',
                    style: TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.bold),
                  ),
                  const Text(
                    'Authentication required to open application',
                    style: TextStyle(color: Colors.white70, fontSize: 14),
                  ),
                  const SizedBox(height: 24),

                  if (registeredList.isNotEmpty) ...[
                    const Align(
                      alignment: Alignment.centerLeft,
                      child: Text('Select Saved Account:', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
                    ),
                    const SizedBox(height: 8),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: registeredList.map((user) {
                          final isSelected = _emailController.text.trim().toLowerCase() == user.email.toLowerCase();
                          return Padding(
                            padding: const EdgeInsets.only(right: 8.0),
                            child: ActionChip(
                              avatar: CircleAvatar(
                                backgroundColor: isSelected ? const Color(0xFF4F46E5) : Colors.grey.shade300,
                                child: Text(user.name[0], style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
                              ),
                              label: Text(user.name),
                              backgroundColor: isSelected ? Colors.white : Colors.white.withOpacity(0.85),
                              labelStyle: TextStyle(color: isSelected ? const Color(0xFF4F46E5) : Colors.black87, fontWeight: FontWeight.bold),
                              onPressed: () {
                                setState(() {
                                  _emailController.text = user.email;
                                });
                              },
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],

                  Container(
                    padding: const EdgeInsets.all(24),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(24),
                      boxShadow: const [
                        BoxShadow(
                          color: Colors.black12,
                          blurRadius: 20,
                          offset: Offset(0, 10),
                        ),
                      ],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Email Address / Username', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.black87)),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _emailController,
                          keyboardType: TextInputType.emailAddress,
                          decoration: InputDecoration(
                            prefixIcon: const Icon(Icons.email_outlined, color: Color(0xFF4F46E5)),
                            hintText: 'e.g. xyze786@gmail.com',
                            filled: true,
                            fillColor: const Color(0xFFF8FAFC),
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                          ),
                        ),
                        const SizedBox(height: 18),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text('Password', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.black87)),
                            GestureDetector(
                              onTap: _showForgotPasswordDialog,
                              child: const Text('Forgot Password?', style: TextStyle(color: Color(0xFF4F46E5), fontWeight: FontWeight.bold, fontSize: 12)),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _passwordController,
                          obscureText: _obscurePassword,
                          decoration: InputDecoration(
                            prefixIcon: const Icon(Icons.lock_outline_rounded, color: Color(0xFF4F46E5)),
                            suffixIcon: IconButton(
                              icon: Icon(_obscurePassword ? Icons.visibility_off_outlined : Icons.visibility_outlined),
                              onPressed: () {
                                setState(() {
                                  _obscurePassword = !_obscurePassword;
                                });
                              },
                            ),
                            hintText: 'Enter account password',
                            filled: true,
                            fillColor: const Color(0xFFF8FAFC),
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                          ),
                        ),
                        const SizedBox(height: 24),
                        SizedBox(
                          width: double.infinity,
                          height: 52,
                          child: ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF4F46E5),
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                              elevation: 4,
                            ),
                            onPressed: _handleLogin,
                            child: const Text('Unlock App →', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),

                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Text("Need a new account? ", style: TextStyle(color: Colors.white70, fontSize: 15)),
                      GestureDetector(
                        onTap: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(builder: (context) => const RegisterScreen()),
                          );
                        },
                        child: const Text(
                          'Register Now',
                          style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 15, decoration: TextDecoration.underline),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ==========================================
// 6. REGISTER / ACCOUNT CREATION SCREEN
// ==========================================
class RegisterScreen extends StatefulWidget {
  const RegisterScreen({Key? key}) : super(key: key);

  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  final TextEditingController _confirmPasswordController = TextEditingController();
  bool _obscurePassword = true;

  void _handleRegister() {
    final name = _nameController.text;
    final email = _emailController.text;
    final password = _passwordController.text;
    final confirmPassword = _confirmPasswordController.text;

    if (password != confirmPassword) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Passwords do not match!'), backgroundColor: Colors.redAccent),
      );
      return;
    }

    final error = AuthStore.instance.register(name, email, password);
    if (error != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error), backgroundColor: Colors.redAccent),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Account registered! Enter your password to login. 🎉'), backgroundColor: Colors.green),
      );
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (context) => LoginScreen(initialEmail: email.trim().toLowerCase())),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            colors: [Color(0xFF7C3AED), Color(0xFFEC4899), Color(0xFFF43F5E)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
        ),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24.0),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    padding: const EdgeInsets.all(18),
                    decoration: const BoxDecoration(
                      color: Colors.white24,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.person_add_alt_1_rounded, size: 50, color: Colors.white),
                  ),
                  const SizedBox(height: 14),
                  const Text('Create Your Account', style: TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.bold)),
                  const Text('Join Signature Maker Pro today', style: TextStyle(color: Colors.white70, fontSize: 14)),
                  const SizedBox(height: 28),

                  Container(
                    padding: const EdgeInsets.all(24),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(24),
                      boxShadow: const [
                        BoxShadow(color: Colors.black12, blurRadius: 20, offset: Offset(0, 10)),
                      ],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Full Name', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.black87)),
                        const SizedBox(height: 6),
                        TextField(
                          controller: _nameController,
                          decoration: InputDecoration(
                            prefixIcon: const Icon(Icons.person_outline_rounded, color: Color(0xFF7C3AED)),
                            hintText: 'e.g. abc...',
                            filled: true,
                            fillColor: const Color(0xFFF8FAFC),
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                          ),
                        ),
                        const SizedBox(height: 14),
                        const Text('Email Address', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.black87)),
                        const SizedBox(height: 6),
                        TextField(
                          controller: _emailController,
                          keyboardType: TextInputType.emailAddress,
                          decoration: InputDecoration(
                            prefixIcon: const Icon(Icons.email_outlined, color: Color(0xFF7C3AED)),
                            hintText: 'e.g. xyze786@gmail.com',
                            filled: true,
                            fillColor: const Color(0xFFF8FAFC),
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                          ),
                        ),
                        const SizedBox(height: 14),
                        const Text('Password', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.black87)),
                        const SizedBox(height: 6),
                        TextField(
                          controller: _passwordController,
                          obscureText: _obscurePassword,
                          decoration: InputDecoration(
                            prefixIcon: const Icon(Icons.lock_outline_rounded, color: Color(0xFF7C3AED)),
                            suffixIcon: IconButton(
                              icon: Icon(_obscurePassword ? Icons.visibility_off_outlined : Icons.visibility_outlined),
                              onPressed: () => setState(() => _obscurePassword = !_obscurePassword),
                            ),
                            hintText: 'Create password',
                            filled: true,
                            fillColor: const Color(0xFFF8FAFC),
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                          ),
                        ),
                        const SizedBox(height: 14),
                        const Text('Confirm Password', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.black87)),
                        const SizedBox(height: 6),
                        TextField(
                          controller: _confirmPasswordController,
                          obscureText: _obscurePassword,
                          decoration: InputDecoration(
                            prefixIcon: const Icon(Icons.lock_clock_outlined, color: Color(0xFF7C3AED)),
                            hintText: 'Re-enter password',
                            filled: true,
                            fillColor: const Color(0xFFF8FAFC),
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                          ),
                        ),
                        const SizedBox(height: 24),
                        SizedBox(
                          width: double.infinity,
                          height: 52,
                          child: ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF7C3AED),
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                              elevation: 4,
                            ),
                            onPressed: _handleRegister,
                            child: const Text('Register & Proceed to Login →', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),

                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Text("Already have an account? ", style: TextStyle(color: Colors.white70, fontSize: 15)),
                      GestureDetector(
                        onTap: () => Navigator.pop(context),
                        child: const Text(
                          'Sign In',
                          style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 15, decoration: TextDecoration.underline),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ==========================================
// 7. MAIN NAVIGATION SHELL
// ==========================================
class MainNavigationScreen extends StatefulWidget {
  final int initialIndex;
  const MainNavigationScreen({Key? key, this.initialIndex = 0}) : super(key: key);

  @override
  State<MainNavigationScreen> createState() => _MainNavigationScreenState();
}

class _MainNavigationScreenState extends State<MainNavigationScreen> {
  late int _currentIndex;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex;
  }

  void _onTabTapped(int index) {
    setState(() {
      _currentIndex = index;
    });
  }

  Future<void> _showExitDialog() async {
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Row(
          children: [
            Icon(Icons.exit_to_app_rounded, color: Color(0xFF4F46E5), size: 28),
            SizedBox(width: 10),
            Text('Exit Application?'),
          ],
        ),
        content: const Text(
          'Are you sure you want to close Signature Maker Pro?',
          style: TextStyle(fontSize: 15),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('No, Stay'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF4F46E5),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Yes, Exit'),
          ),
        ],
      ),
    );

    if (result == true) {
      SystemNavigator.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (_currentIndex != 0) {
          setState(() {
            _currentIndex = 0;
          });
        } else {
          _showExitDialog();
        }
      },
      child: Scaffold(
        body: IndexedStack(
          index: _currentIndex,
          children: [
            HomeScreen(onSwitchTab: _onTabTapped),
            const CreateSignatureScreen(),
            const MySignaturesScreen(),
            const SignImageScreen(),
          ],
        ),
        bottomNavigationBar: Container(
          decoration: const BoxDecoration(
            boxShadow: [
              BoxShadow(color: Colors.black12, blurRadius: 15, offset: Offset(0, -3)),
            ],
          ),
          child: BottomNavigationBar(
            currentIndex: _currentIndex,
            type: BottomNavigationBarType.fixed,
            selectedItemColor: const Color(0xFF4F46E5),
            unselectedItemColor: Colors.grey.shade500,
            backgroundColor: Colors.white,
            selectedFontSize: 12,
            unselectedFontSize: 12,
            elevation: 0,
            onTap: _onTabTapped,
            items: const [
              BottomNavigationBarItem(icon: Icon(Icons.home_rounded), label: 'Home'),
              BottomNavigationBarItem(icon: Icon(Icons.draw_rounded), label: 'Create'),
              BottomNavigationBarItem(icon: Icon(Icons.folder_special_rounded), label: 'Signatures'),
              BottomNavigationBarItem(icon: Icon(Icons.verified_user_rounded), label: 'Sign File'),
            ],
          ),
        ),
      ),
    );
  }
}

// ==========================================
// 8. HOME SCREEN (STRONG & CONTINUOUS MOTION)
// ==========================================
class HomeScreen extends StatefulWidget {
  final Function(int) onSwitchTab;
  const HomeScreen({Key? key, required this.onSwitchTab}) : super(key: key);

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen>
    with TickerProviderStateMixin {
  late final AnimationController _entranceController;
  late final AnimationController _pulseController;
  late final Animation<double> _pulseAnimation;

  bool _pressedHero1 = false;
  bool _pressedHero2 = false;
  bool _pressedQuick1 = false;
  bool _pressedQuick2 = false;

  @override
  void initState() {
    super.initState();
    _entranceController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1050),
    )..forward();

    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    )..repeat(reverse: true);

    _pulseAnimation = Tween<double>(begin: -4.0, end: 4.0).animate(
      CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut),
    );
  }

  @override
  void dispose() {
    _entranceController.dispose();
    _pulseController.dispose();
    super.dispose();
  }

  Widget _staggeredItem({
    required int index,
    required Widget child,
  }) {
    final double start = (index * 0.13).clamp(0.0, 0.65);
    final double end = (start + 0.35).clamp(0.0, 1.0);
    final curved = CurvedAnimation(
      parent: _entranceController,
      curve: Interval(start, end, curve: Curves.easeOutBack),
    );

    return AnimatedBuilder(
      animation: curved,
      builder: (context, inner) {
        final v = curved.value.clamp(0.0, 1.15);
        return Opacity(
          opacity: v.clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(0, 42 * (1.0 - v.clamp(0.0, 1.0))),
            child: Transform.scale(
              scale: 0.88 + (0.12 * v.clamp(0.0, 1.0)),
              child: inner,
            ),
          ),
        );
      },
      child: child,
    );
  }

  void _showProfileModal(BuildContext context) {
    final user = AuthStore.instance.currentUser;
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (context) => Padding(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              decoration: const BoxDecoration(color: Color(0xFFEEF2FF), shape: BoxShape.circle),
              child: const Icon(Icons.person_rounded, size: 48, color: Color(0xFF4F46E5)),
            ),
            const SizedBox(height: 12),
            Text(user?.name ?? 'Siraj Ahmad', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
            Text(user?.email ?? 'sirajahmad546@gmail.com', style: TextStyle(color: Colors.grey.shade600)),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              decoration: BoxDecoration(color: Colors.green.shade50, borderRadius: BorderRadius.circular(12)),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.check_circle_rounded, color: Colors.green.shade700, size: 18),
                  const SizedBox(width: 8),
                  Text('Account Status: Active & Verified', style: TextStyle(color: Colors.green.shade800, fontWeight: FontWeight.bold, fontSize: 13)),
                ],
              ),
            ),
            const SizedBox(height: 16),
            ListenableBuilder(
              listenable: AuthStore.instance,
              builder: (context, _) {
                return SwitchListTile(
                  secondary: const Icon(Icons.dark_mode_rounded, color: Color(0xFF4F46E5)),
                  title: const Text('Dark Mode', style: TextStyle(fontWeight: FontWeight.bold)),
                  value: AuthStore.instance.isDarkMode,
                  onChanged: (val) {
                    AuthStore.instance.toggleTheme(val);
                  },
                );
              },
            ),
            const SizedBox(height: 8),
            ListenableBuilder(
              listenable: AuthStore.instance,
              builder: (context, _) {
                final hasPin = AuthStore.instance.hasPinProtection;
                return SwitchListTile(
                  secondary: const Icon(Icons.security_rounded, color: Color(0xFF4F46E5)),
                  title: const Text('Security PIN Lock', style: TextStyle(fontWeight: FontWeight.bold)),
                  subtitle: Text(hasPin ? 'Signatures protected with 4-digit PIN' : 'Secure signatures with PIN', style: TextStyle(fontSize: 12, color: Colors.grey.shade600)),
                  value: hasPin,
                  onChanged: (val) {
                    if (val) {
                      _showSetPinDialog(context);
                    } else {
                      AuthStore.instance.removePin();
                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Security PIN removed')));
                    }
                  },
                );
              },
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.red.shade50,
                  foregroundColor: Colors.red,
                  elevation: 0,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                onPressed: () {
                  AuthStore.instance.logout();
                  Navigator.pushAndRemoveUntil(
                    context,
                    MaterialPageRoute(builder: (context) => const LoginScreen()),
                        (route) => false,
                  );
                },
                icon: const Icon(Icons.logout_rounded),
                label: const Text('Log Out', style: TextStyle(fontWeight: FontWeight.bold)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showSetPinDialog(BuildContext context) {
    final TextEditingController pinController = TextEditingController();
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Row(
          children: [
            Icon(Icons.lock_rounded, color: Color(0xFF4F46E5)),
            SizedBox(width: 10),
            Text('Set 4-Digit PIN'),
          ],
        ),
        content: TextField(
          controller: pinController,
          keyboardType: TextInputType.number,
          maxLength: 4,
          obscureText: true,
          decoration: InputDecoration(
            hintText: 'Enter 4-digit PIN',
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF4F46E5), foregroundColor: Colors.white),
            onPressed: () {
              if (pinController.text.length == 4) {
                AuthStore.instance.setPin(pinController.text);
                Navigator.pop(context);
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Security PIN successfully enabled! 🔒')));
              } else {
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Please enter exactly 4 digits!'), backgroundColor: Colors.redAccent));
              }
            },
            child: const Text('Save PIN'),
          ),
        ],
      ),
    );
  }

  Widget _floatingIconBadge(IconData icon) {
    return AnimatedBuilder(
      animation: _pulseAnimation,
      builder: (context, child) {
        return Transform.translate(
          offset: Offset(0, _pulseAnimation.value),
          child: child,
        );
      },
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: const BoxDecoration(color: Colors.white24, shape: BoxShape.circle),
        child: Icon(icon, color: Colors.white, size: 28),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0.5,
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                gradient: const LinearGradient(colors: [Color(0xFF4F46E5), Color(0xFF7C3AED)]),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(Icons.draw_rounded, color: Colors.white, size: 20),
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Text(
                'Signature Maker',
                style: TextStyle(color: Colors.black87, fontWeight: FontWeight.w800, fontSize: 17),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.animation_rounded, color: Color(0xFF4F46E5)),
            tooltip: 'Replay Entrance Motion',
            onPressed: () {
              _entranceController.forward(from: 0.0);
            },
          ),
          IconButton(
            icon: const Icon(Icons.notifications_none_rounded, color: Colors.black87),
            onPressed: () {
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('No new notifications')));
            },
          ),
          GestureDetector(
            onTap: () => _showProfileModal(context),
            child: Container(
              margin: const EdgeInsets.only(right: 16),
              padding: const EdgeInsets.all(2),
              decoration: const BoxDecoration(
                gradient: LinearGradient(colors: [Color(0xFF4F46E5), Color(0xFFEC4899)]),
                shape: BoxShape.circle,
              ),
              child: CircleAvatar(
                radius: 16,
                backgroundColor: Colors.white,
                child: Text(
                  (AuthStore.instance.currentUser?.name.isNotEmpty ?? false)
                      ? AuthStore.instance.currentUser!.name[0].toUpperCase()
                      : 'S',
                  style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF4F46E5)),
                ),
              ),
            ),
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: SignatureStore.instance,
        builder: (context, _) {
          final recentSigs = SignatureStore.instance.signatures;
          final userName = AuthStore.instance.currentUser?.name ?? 'Siraj Ahmad';

          return SingleChildScrollView(
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _staggeredItem(
                  index: 0,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Good day, $userName 👋', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                      Text('Create, manage & stamp digital signatures', style: TextStyle(color: Colors.grey.shade600, fontSize: 13)),
                    ],
                  ),
                ),
                const SizedBox(height: 20),

                // Hero Card 1: Create Custom Signature
                _staggeredItem(
                  index: 1,
                  child: GestureDetector(
                    onTapDown: (_) => setState(() => _pressedHero1 = true),
                    onTapCancel: () => setState(() => _pressedHero1 = false),
                    onTapUp: (_) {
                      setState(() => _pressedHero1 = false);
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (context) => const AdvancedSignatureScreen(),
                        ),
                      );
                    },
                    child: AnimatedScale(
                      scale: _pressedHero1 ? 0.94 : 1.0,
                      duration: const Duration(milliseconds: 140),
                      curve: Curves.easeOutCubic,
                      child: Container(
                        padding: const EdgeInsets.all(20),
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            colors: [Color(0xFF4F46E5), Color(0xFF7C3AED), Color(0xFFEC4899)],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          ),
                          borderRadius: BorderRadius.circular(22),
                          boxShadow: [
                            BoxShadow(color: const Color(0xFF4F46E5).withOpacity(0.35), blurRadius: 15, offset: const Offset(0, 8)),
                          ],
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                _floatingIconBadge(Icons.edit_note_rounded),
                                const SizedBox(width: 12),
                                const Expanded(
                                  child: Text('Create Custom Signature', style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold)),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            const Text('Design smooth vector signatures with vibrant colors & transparent export.', style: TextStyle(color: Colors.white70, fontSize: 13)),
                            const SizedBox(height: 18),
                            ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.white,
                                foregroundColor: const Color(0xFF4F46E5),
                                padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                elevation: 3,
                              ),
                              onPressed: () {
                                Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (context) => const AdvancedSignatureScreen(),
                                  ),
                                );
                              },
                              child: const Text('Create Now →', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 14),

                // Hero Card 2: Auto-Signature Generator
                _staggeredItem(
                  index: 2,
                  child: GestureDetector(
                    onTapDown: (_) => setState(() => _pressedHero2 = true),
                    onTapCancel: () => setState(() => _pressedHero2 = false),
                    onTapUp: (_) {
                      setState(() => _pressedHero2 = false);
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (context) => const AutoSignatureScreen()),
                      );
                    },
                    child: AnimatedScale(
                      scale: _pressedHero2 ? 0.94 : 1.0,
                      duration: const Duration(milliseconds: 140),
                      curve: Curves.easeOutCubic,
                      child: Container(
                        padding: const EdgeInsets.all(20),
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            colors: [Color(0xFF06B6D4), Color(0xFF3B82F6), Color(0xFF1D4ED8)],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          ),
                          borderRadius: BorderRadius.circular(22),
                          boxShadow: [
                            BoxShadow(color: const Color(0xFF06B6D4).withOpacity(0.35), blurRadius: 15, offset: const Offset(0, 8)),
                          ],
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                _floatingIconBadge(Icons.auto_awesome_rounded),
                                const SizedBox(width: 12),
                                const Expanded(
                                  child: Text('Auto-Signature Generator ✍️', style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold)),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            const Text('Type your name and instantly generate 20 calligraphy signatures.', style: TextStyle(color: Colors.white70, fontSize: 13)),
                            const SizedBox(height: 18),
                            ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.white,
                                foregroundColor: const Color(0xFF06B6D4),
                                padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                elevation: 3,
                              ),
                              onPressed: () {
                                Navigator.push(
                                  context,
                                  MaterialPageRoute(builder: (context) => const AutoSignatureScreen()),
                                );
                              },
                              child: const Text('Generate Auto-Sign →', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 20),

                // Quick Action Row
                _staggeredItem(
                  index: 3,
                  child: Row(
                    children: [
                      Expanded(
                        child: GestureDetector(
                          onTapDown: (_) => setState(() => _pressedQuick1 = true),
                          onTapCancel: () => setState(() => _pressedQuick1 = false),
                          onTapUp: (_) {
                            setState(() => _pressedQuick1 = false);
                            widget.onSwitchTab(2);
                          },
                          child: AnimatedScale(
                            scale: _pressedQuick1 ? 0.94 : 1.0,
                            duration: const Duration(milliseconds: 130),
                            curve: Curves.easeOutCubic,
                            child: Container(
                              padding: const EdgeInsets.all(16),
                              decoration: BoxDecoration(
                                gradient: const LinearGradient(colors: [Color(0xFF06B6D4), Color(0xFF3B82F6)]),
                                borderRadius: BorderRadius.circular(18),
                                boxShadow: [
                                  BoxShadow(color: const Color(0xFF06B6D4).withOpacity(0.3), blurRadius: 10, offset: const Offset(0, 4)),
                                ],
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Icon(Icons.folder_copy_rounded, color: Colors.white, size: 28),
                                  const SizedBox(height: 12),
                                  const Text('My Signatures', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 15)),
                                  Text('${recentSigs.length} Saved', style: const TextStyle(color: Colors.white70, fontSize: 12)),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: GestureDetector(
                          onTapDown: (_) => setState(() => _pressedQuick2 = true),
                          onTapCancel: () => setState(() => _pressedQuick2 = false),
                          onTapUp: (_) {
                            setState(() => _pressedQuick2 = false);
                            widget.onSwitchTab(3);
                          },
                          child: AnimatedScale(
                            scale: _pressedQuick2 ? 0.94 : 1.0,
                            duration: const Duration(milliseconds: 130),
                            curve: Curves.easeOutCubic,
                            child: Container(
                              padding: const EdgeInsets.all(16),
                              decoration: BoxDecoration(
                                gradient: const LinearGradient(colors: [Color(0xFFF59E0B), Color(0xFFEF4444)]),
                                borderRadius: BorderRadius.circular(18),
                                boxShadow: [
                                  BoxShadow(color: const Color(0xFFF59E0B).withOpacity(0.3), blurRadius: 10, offset: const Offset(0, 4)),
                                ],
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Icon(Icons.picture_as_pdf_rounded, color: Colors.white, size: 28),
                                  const SizedBox(height: 12),
                                  const Text('Sign PDF / PNG', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 15)),
                                  const Text('Quick Stamp', style: TextStyle(color: Colors.white70, fontSize: 12)),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 24),

                _staggeredItem(
                  index: 4,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Recent Signatures', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                      TextButton(
                        onPressed: () => widget.onSwitchTab(2),
                        child: const Text('View All', style: TextStyle(color: Color(0xFF4F46E5), fontWeight: FontWeight.bold)),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),

                if (recentSigs.isEmpty)
                  Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24.0),
                      child: Text('No signatures created yet.', style: TextStyle(color: Colors.grey.shade600)),
                    ),
                  )
                else
                  ...recentSigs.take(4).toList().asMap().entries.map(
                        (entry) => _buildAnimatedSignatureTile(context, entry.value, entry.key),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildAnimatedSignatureTile(BuildContext context, SavedSignature sig, int idx) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.0, end: 1.0),
      duration: Duration(milliseconds: 520 + (idx * 130)),
      curve: Curves.easeOutCubic,
      builder: (context, value, child) {
        return Opacity(
          opacity: value,
          child: Transform.translate(
            offset: Offset(40 * (1.0 - value), 0),
            child: child,
          ),
        );
      },
      child: _buildSignatureTile(context, sig),
    );
  }

  Widget _buildSignatureTile(BuildContext context, SavedSignature sig) {
    return GestureDetector(
      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (context) => PreviewScreen(signature: sig))),
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          boxShadow: const [
            BoxShadow(color: Colors.black12, blurRadius: 8, offset: Offset(0, 2)),
          ],
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Row(
                children: [
                  Container(
                    width: 50,
                    height: 50,
                    padding: sig.pickedImageBytes != null
                        ? const EdgeInsets.all(4)
                        : const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: sig.color.withOpacity(0.12),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: sig.pickedImageBytes != null
                        ? ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Image.memory(
                        sig.pickedImageBytes!,
                        fit: BoxFit.contain,
                      ),
                    )
                        : Icon(
                      sig.galleryImageName != null
                          ? Icons.image_search_rounded
                          : Icons.gesture_rounded,
                      color: sig.color,
                      size: 26,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          sig.title,
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 3),
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(color: sig.color.withOpacity(0.1), borderRadius: BorderRadius.circular(6)),
                              child: Text(sig.category, style: TextStyle(color: sig.color, fontSize: 11, fontWeight: FontWeight.bold)),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                sig.date,
                                style: TextStyle(color: Colors.grey.shade500, fontSize: 12),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            PopupMenuButton<String>(
              icon: const Icon(Icons.more_vert_rounded, color: Colors.grey),
              onSelected: (val) {
                if (val == 'view') {
                  Navigator.push(context, MaterialPageRoute(builder: (context) => PreviewScreen(signature: sig)));
                } else if (val == 'delete') {
                  SignatureStore.instance.deleteSignature(sig.id);
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Signature deleted')));
                }
              },
              itemBuilder: (context) => [
                const PopupMenuItem(value: 'view', child: Text('View & Export')),
                const PopupMenuItem(value: 'delete', child: Text('Delete', style: TextStyle(color: Colors.red))),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ==========================================
// 9. CREATE SIGNATURE SCREEN (REAL GALLERY PICKER & CANVAS UPLOAD)
// ==========================================
class CreateSignatureScreen extends StatefulWidget {
  const CreateSignatureScreen({Key? key}) : super(key: key);

  @override
  State<CreateSignatureScreen> createState() => _CreateSignatureScreenState();
}

class _CreateSignatureScreenState extends State<CreateSignatureScreen> {
  final ValueNotifier<List<DrawnStroke>> _strokesNotifier = ValueNotifier([]);
  final List<DrawnStroke> _redoStrokes = [];
  final ImagePicker _picker = ImagePicker();
  Color _selectedColor = const Color(0xFF4F46E5);
  double _strokeWidth = 4.0;
  List<Offset> _currentPoints = [];
  final TextEditingController _titleController = TextEditingController(text: 'Official Executive Sign');
  String _selectedCategory = 'Official';
  String? _galleryImageName;
  Uint8List? _pickedImageBytes;
  bool _showGridGuidelines = true;

  final List<Color> _palette = const [
    Color(0xFF4F46E5), // Indigo
    Color(0xFF10B981), // Emerald
    Color(0xFFEF4444), // Ruby Red
    Color(0xFFF59E0B), // Amber
    Color(0xFF8B5CF6), // Purple
    Color(0xFF06B6D4), // Cyan
    Color(0xFF000000), // Black
  ];

  void _clearCanvas() {
    _strokesNotifier.value = [];
    _redoStrokes.clear();
    _currentPoints = [];
    setState(() {
      _galleryImageName = null;
      _pickedImageBytes = null;
    });
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Canvas cleared')));
  }

  void _undoStroke() {
    if (_strokesNotifier.value.isNotEmpty) {
      final updated = List<DrawnStroke>.from(_strokesNotifier.value);
      final popped = updated.removeLast();
      _redoStrokes.add(popped);
      _strokesNotifier.value = updated;
    }
  }

  void _redoStroke() {
    if (_redoStrokes.isNotEmpty) {
      final updated = List<DrawnStroke>.from(_strokesNotifier.value);
      final restored = _redoStrokes.removeLast();
      updated.add(restored);
      _strokesNotifier.value = updated;
    }
  }

  Future<void> _pickFromGallery() async {
    try {
      final XFile? image = await _picker.pickImage(
        source: ImageSource.gallery,
        imageQuality: 90,
      );
      if (image == null) return;

      final bytes = await image.readAsBytes();
      if (!mounted) return;

      setState(() {
        _galleryImageName = image.name;
        _pickedImageBytes = bytes;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Uploaded ${image.name} from Gallery! 🖼️')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not open gallery: $e')),
      );
    }
  }

  void _saveSignature() {
    if (_strokesNotifier.value.isEmpty && _currentPoints.isEmpty && _pickedImageBytes == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please draw or pick a signature photo from Gallery first!')),
      );
      return;
    }

    final sigTitle = _titleController.text.trim();
    SignatureStore.instance.addSignature(
      sigTitle,
      _selectedCategory,
      _selectedColor,
      _strokesNotifier.value,
      galleryImageName: _galleryImageName,
      pickedImageBytes: _pickedImageBytes,
    );

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Signature saved successfully! 🎉')),
    );

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => PreviewScreen(
          signature: SignatureStore.instance.signatures.first,
        ),
      ),
    );
  }

  @override
  void dispose() {
    _strokesNotifier.dispose();
    _titleController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Create Signature', style: TextStyle(color: Colors.black87, fontWeight: FontWeight.bold)),
        backgroundColor: Colors.white,
        elevation: 0.5,
        actions: [
          IconButton(
            icon: Icon(_showGridGuidelines ? Icons.grid_on_rounded : Icons.grid_off_rounded, color: const Color(0xFF4F46E5)),
            tooltip: 'Toggle Grid Guidelines',
            onPressed: () => setState(() => _showGridGuidelines = !_showGridGuidelines),
          ),
          IconButton(
            icon: const Icon(Icons.undo_rounded, color: Colors.black87),
            tooltip: 'Undo',
            onPressed: _undoStroke,
          ),
          IconButton(
            icon: const Icon(Icons.redo_rounded, color: Colors.black87),
            tooltip: 'Redo',
            onPressed: _redoStroke,
          ),
          IconButton(
            icon: const Icon(Icons.refresh_rounded, color: Colors.black87),
            tooltip: 'Clear Canvas',
            onPressed: _clearCanvas,
          ),
        ],
      ),
      body: SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _titleController,
              decoration: InputDecoration(
                labelText: 'Signature Title',
                hintText: 'e.g. Contract Sign',
                filled: true,
                fillColor: Colors.white,
                prefixIcon: const Icon(Icons.edit_note_rounded, color: Color(0xFF4F46E5)),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
              ),
            ),
            const SizedBox(height: 14),

            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: ['Official', 'Personal', 'Bank', 'Initials', 'Stamp'].map((cat) {
                  final isSelected = _selectedCategory == cat;
                  return Padding(
                    padding: const EdgeInsets.only(right: 8.0),
                    child: ChoiceChip(
                      label: Text(cat),
                      selected: isSelected,
                      selectedColor: const Color(0xFF4F46E5),
                      labelStyle: TextStyle(color: isSelected ? Colors.white : Colors.black87, fontWeight: FontWeight.bold),
                      onSelected: (val) {
                        if (val) setState(() => _selectedCategory = cat);
                      },
                    ),
                  );
                }).toList(),
              ),
            ),
            const SizedBox(height: 16),

            SizedBox(
              width: double.infinity,
              height: 46,
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFF4F46E5),
                  side: const BorderSide(color: Color(0xFF4F46E5), width: 1.5),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                onPressed: _pickFromGallery,
                icon: const Icon(Icons.photo_library_outlined),
                label: Text(
                  _galleryImageName == null
                      ? 'Pick Signature from Gallery 🖼️'
                      : 'Picked: $_galleryImageName (Change)',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            const SizedBox(height: 16),

            // Canvas Box with Uploaded Gallery Image & Smooth Vector Painting
            Container(
              height: 260,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: _selectedColor.withOpacity(0.4), width: 2),
                boxShadow: [
                  BoxShadow(color: _selectedColor.withOpacity(0.1), blurRadius: 12, offset: const Offset(0, 4)),
                ],
              ),
              child: Stack(
                children: [
                  if (_showGridGuidelines)
                    Positioned.fill(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(20),
                        child: CustomPaint(
                          painter: SignatureGridPainter(),
                        ),
                      ),
                    ),
                  if (_pickedImageBytes != null)
                    Positioned.fill(
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Image.memory(
                          _pickedImageBytes!,
                          fit: BoxFit.contain,
                        ),
                      ),
                    ),
                  RepaintBoundary(
                    child: ValueListenableBuilder<List<DrawnStroke>>(
                      valueListenable: _strokesNotifier,
                      builder: (context, strokes, _) {
                        return GestureDetector(
                          onPanStart: (details) {
                            _redoStrokes.clear();
                            _currentPoints = [details.localPosition];
                          },
                          onPanUpdate: (details) {
                            _currentPoints.add(details.localPosition);
                            final updated = List<DrawnStroke>.from(_strokesNotifier.value);
                            if (updated.isNotEmpty && updated.last.isLive) {
                              updated.removeLast();
                            }
                            updated.add(DrawnStroke(
                              points: List.from(_currentPoints),
                              color: _selectedColor,
                              width: _strokeWidth,
                              isLive: true,
                            ));
                            _strokesNotifier.value = updated;
                          },
                          onPanEnd: (details) {
                            final updated = List<DrawnStroke>.from(_strokesNotifier.value);
                            if (updated.isNotEmpty && updated.last.isLive) {
                              final last = updated.removeLast();
                              updated.add(DrawnStroke(
                                points: last.points,
                                color: last.color,
                                width: last.width,
                                isLive: false,
                              ));
                            }
                            _strokesNotifier.value = updated;
                            _currentPoints = [];
                          },
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(20),
                            child: CustomPaint(
                              painter: FastSignaturePainter(strokes: strokes),
                              size: Size.infinite,
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  Positioned(
                    bottom: 12,
                    right: 12,
                    child: Container(
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        boxShadow: const [BoxShadow(color: Colors.black12, blurRadius: 4)],
                      ),
                      child: IconButton(
                        icon: const Icon(Icons.delete_outline_rounded, color: Colors.redAccent),
                        tooltip: 'Clear Canvas',
                        onPressed: _clearCanvas,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),

            const Text('Ink Color Palette:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: _palette.map((color) => _colorButton(color)).toList(),
            ),
            const SizedBox(height: 20),

            Row(
              children: [
                const Text('Thickness:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                Expanded(
                  child: Slider(
                    value: _strokeWidth,
                    min: 1.5,
                    max: 8.0,
                    activeColor: _selectedColor,
                    onChanged: (val) => setState(() => _strokeWidth = val),
                  ),
                ),
                Text('${_strokeWidth.toStringAsFixed(1)}px', style: const TextStyle(fontWeight: FontWeight.bold)),
              ],
            ),
            const SizedBox(height: 20),

            SizedBox(
              width: double.infinity,
              height: 52,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF4F46E5),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  elevation: 4,
                ),
                onPressed: _saveSignature,
                icon: const Icon(Icons.check_circle_rounded),
                label: const Text('Save & Store Signature', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _colorButton(Color color) {
    final isSelected = _selectedColor == color;
    return GestureDetector(
      onTap: () => setState(() => _selectedColor = color),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        width: isSelected ? 42 : 36,
        height: isSelected ? 42 : 36,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: Border.all(color: isSelected ? Colors.black87 : Colors.transparent, width: 3),
          boxShadow: isSelected ? [BoxShadow(color: color.withOpacity(0.4), blurRadius: 8, offset: const Offset(0, 3))] : [],
        ),
      ),
    );
  }
}

// ==========================================
// AUTO-SIGNATURE GENERATOR SCREEN (20 CALLIGRAPHY VECTOR STYLES)
// ==========================================
enum CalligraphyFlourishType {
  flowingLoop,
  executiveSweep,
  royalQuill,
  minimalistInk,
  monogramCrest,
  studioEdge,
  ribbonTail,
  doubleUnderline,
  ceoUnderline,
  minimalDot,
  sharpSlash,
  lassoLoop,
  quillCurve,
  waveStrike,
  heritageUnderline,
  classicSwoosh,
  elegantBracket,
  risingTail,
  architectLine,
  rapidStrike,
}

class SignatureStylePreset {
  final int number;
  final String name;
  final String tag;
  final TextStyle Function({Color? color, double? fontSize, FontWeight? fontWeight}) fontBuilder;
  final double skewX;
  final double letterSpacing;
  final FontWeight fontWeight;
  final CalligraphyFlourishType flourish;
  final bool uppercase;

  const SignatureStylePreset({
    required this.number,
    required this.name,
    required this.tag,
    required this.fontBuilder,
    required this.skewX,
    required this.letterSpacing,
    required this.fontWeight,
    required this.flourish,
    this.uppercase = false,
  });
}

class CalligraphySignaturePainter extends CustomPainter {
  final String text;
  final SignatureStylePreset preset;
  final Color color;
  final bool isThumbnail;

  CalligraphySignaturePainter({
    required this.text,
    required this.preset,
    required this.color,
    this.isThumbnail = false,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final raw = text.trim().isEmpty ? 'Hassan Mehmood' : text.trim();
    final displayText = preset.uppercase ? raw.toUpperCase() : raw;
    final bool isMonogram = preset.flourish == CalligraphyFlourishType.monogramCrest;

    // Auto-fit font size so full name NEVER truncates with "..."
    double fontSize = isThumbnail ? 28.0 : 54.0;
    const double minFontSize = 10.5;
    final double maxAllowedWidth = size.width * (isMonogram ? 0.68 : 0.84);
    final double maxAllowedHeight = size.height * 0.62;

    late TextPainter textPainter;

    while (fontSize >= minFontSize) {
      final style = preset
          .fontBuilder(
        color: color,
        fontSize: fontSize,
        fontWeight: preset.fontWeight,
      )
          .copyWith(letterSpacing: preset.letterSpacing);

      textPainter = TextPainter(
        text: TextSpan(text: displayText, style: style),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();

      if (textPainter.width <= maxAllowedWidth &&
          textPainter.height <= maxAllowedHeight) {
        break;
      }
      fontSize -= 1.5;
    }

    final double textW = textPainter.width;
    final double textH = textPainter.height;
    final double monogramOffset = isMonogram ? (isThumbnail ? 14.0 : 26.0) : 0.0;
    final double centerX = (size.width / 2) + monogramOffset;
    final double centerY = size.height * 0.46;

    canvas.save();
    canvas.translate(centerX, centerY);
    canvas.skew(preset.skewX, 0.0);

    final Offset topLeft = Offset(-textW / 2, -textH / 2);
    textPainter.paint(canvas, topLeft);

    final Paint strokePaint = Paint()
      ..color = color.withOpacity(0.90)
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = isThumbnail ? 1.5 : 2.6;

    final double leftX = -textW / 2 - (isThumbnail ? 4 : 10);
    final double rightX = textW / 2 + (isThumbnail ? 6 : 16);
    final double baseLineY = textH * 0.36;
    final Path path = Path();

    switch (preset.flourish) {
      case CalligraphyFlourishType.flowingLoop:
        path.moveTo(rightX - 6, baseLineY - 4);
        path.cubicTo(rightX + 16, baseLineY - 14, rightX + 10, baseLineY + 14, leftX, baseLineY + 7);
        break;

      case CalligraphyFlourishType.executiveSweep:
        path.moveTo(leftX, baseLineY + 7);
        path.quadraticBezierTo(0, baseLineY + 14, rightX + 10, baseLineY - 8);
        break;

      case CalligraphyFlourishType.royalQuill:
        path.moveTo(leftX - 2, -textH * 0.32);
        path.quadraticBezierTo(0, -textH * 0.62, rightX + 2, -textH * 0.32);
        path.moveTo(leftX, baseLineY + 6);
        path.quadraticBezierTo(0, baseLineY + 11, rightX + 4, baseLineY + 2);
        break;

      case CalligraphyFlourishType.minimalistInk:
        path.moveTo(leftX + 4, baseLineY + 6);
        path.lineTo(rightX + 4, baseLineY + 2);
        canvas.drawCircle(
          Offset(rightX + (isThumbnail ? 7 : 12), baseLineY + 8),
          isThumbnail ? 1.4 : 2.4,
          Paint()..color = color,
        );
        break;

      case CalligraphyFlourishType.monogramCrest:
        final double radius = isThumbnail ? 12.0 : 22.0;
        final Offset sealCenter = Offset(leftX - radius - (isThumbnail ? 4 : 8), 0);
        canvas.drawOval(
          Rect.fromCenter(center: sealCenter, width: radius * 2.1, height: radius * 1.8),
          strokePaint,
        );
        final initialStyle = preset.fontBuilder(
          color: color,
          fontSize: isThumbnail ? 15.0 : 28.0,
          fontWeight: FontWeight.w700,
        );
        final initialPainter = TextPainter(
          text: TextSpan(text: displayText[0].toUpperCase(), style: initialStyle),
          textDirection: TextDirection.ltr,
        )..layout();
        initialPainter.paint(
          canvas,
          sealCenter - Offset(initialPainter.width / 2, initialPainter.height / 2),
        );
        path.moveTo(leftX, baseLineY + 6);
        path.quadraticBezierTo(0, baseLineY + 10, rightX, baseLineY + 4);
        break;

      case CalligraphyFlourishType.studioEdge:
      case CalligraphyFlourishType.risingTail:
        path.moveTo(leftX + 4, baseLineY + 8);
        path.cubicTo(-textW * 0.1, baseLineY + 14, textW * 0.35, baseLineY + 8, rightX + 12, baseLineY - textH * 0.32);
        break;

      case CalligraphyFlourishType.doubleUnderline:
        path.moveTo(leftX, baseLineY + 5);
        path.quadraticBezierTo(0, baseLineY + 9, rightX, baseLineY + 3);
        path.moveTo(leftX + textW * 0.16, baseLineY + 11);
        path.quadraticBezierTo(0, baseLineY + 14, rightX - textW * 0.10, baseLineY + 9);
        break;

      case CalligraphyFlourishType.ceoUnderline:
        path.moveTo(leftX, baseLineY + 6);
        path.lineTo(rightX, baseLineY + 6);
        path.moveTo(rightX - 16, baseLineY + 11);
        path.lineTo(rightX + 4, baseLineY + 11);
        break;

      case CalligraphyFlourishType.minimalDot:
        path.moveTo(leftX + textW * 0.1, baseLineY + 6);
        path.quadraticBezierTo(0, baseLineY + 10, rightX - textW * 0.1, baseLineY + 6);
        break;

      case CalligraphyFlourishType.sharpSlash:
      case CalligraphyFlourishType.rapidStrike:
        path.moveTo(leftX, baseLineY + 10);
        path.lineTo(rightX + 10, baseLineY - 6);
        break;

      case CalligraphyFlourishType.lassoLoop:
        path.moveTo(leftX, baseLineY + 4);
        path.quadraticBezierTo(0, baseLineY + 14, rightX, baseLineY + 2);
        path.quadraticBezierTo(rightX + 12, baseLineY - 8, rightX - 10, baseLineY - 8);
        break;

      case CalligraphyFlourishType.elegantBracket:
        path.moveTo(leftX - 4, -textH * 0.22);
        path.quadraticBezierTo(leftX - 12, 0, leftX - 4, baseLineY + 6);
        path.moveTo(rightX + 4, -textH * 0.22);
        path.quadraticBezierTo(rightX + 12, 0, rightX + 4, baseLineY + 6);
        break;

      case CalligraphyFlourishType.waveStrike:
        path.moveTo(leftX, baseLineY + 6);
        path.cubicTo(-textW * 0.2, baseLineY + 14, textW * 0.2, baseLineY - 2, rightX + 6, baseLineY + 6);
        break;

      case CalligraphyFlourishType.ribbonTail:
      case CalligraphyFlourishType.quillCurve:
      case CalligraphyFlourishType.heritageUnderline:
      case CalligraphyFlourishType.classicSwoosh:
      case CalligraphyFlourishType.architectLine:
        path.moveTo(leftX, baseLineY + 5);
        path.cubicTo(-textW * 0.15, baseLineY + 15, textW * 0.2, baseLineY + 2, rightX + 8, baseLineY - 4);
        break;
    }

    canvas.drawPath(path, strokePaint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CalligraphySignaturePainter oldDelegate) {
    return oldDelegate.text != text ||
        oldDelegate.preset.number != preset.number ||
        oldDelegate.color != color ||
        oldDelegate.isThumbnail != isThumbnail;
  }
}

Future<Uint8List?> renderCalligraphyToPngBytes({
  required String text,
  required Color color,
  required SignatureStylePreset preset,
  double width = 900,
  double height = 360,
}) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  final painter = CalligraphySignaturePainter(
    text: text,
    color: color,
    preset: preset,
    isThumbnail: false,
  );
  painter.paint(canvas, Size(width, height));
  final picture = recorder.endRecording();
  final image = await picture.toImage(width.toInt(), height.toInt());
  final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
  return byteData?.buffer.asUint8List();
}

class AutoSignatureScreen extends StatefulWidget {
  const AutoSignatureScreen({Key? key}) : super(key: key);

  @override
  State<AutoSignatureScreen> createState() => _AutoSignatureScreenState();
}

class _AutoSignatureScreenState extends State<AutoSignatureScreen>
    with SingleTickerProviderStateMixin {
  late final TextEditingController _nameController;
  late final AnimationController _entranceController;
  Color _selectedColor = const Color(0xFF4F46E5);
  int _selectedStyleIndex = 0;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    final currentUserName = AuthStore.instance.currentUser?.name ?? 'Hassan Mehmood';
    _nameController = TextEditingController(text: currentUserName);

    _entranceController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 700),
    )..forward();
  }

  final List<Color> _palette = const [
    Color(0xFF4F46E5), // Indigo
    Color(0xFF10B981), // Emerald
    Color(0xFFEF4444), // Ruby Red
    Color(0xFFF59E0B), // Amber
    Color(0xFF8B5CF6), // Purple
    Color(0xFF000000), // Black
  ];

  static final List<SignatureStylePreset> _fontStyles = [
    SignatureStylePreset(
      number: 1,
      name: 'Flowing Loop',
      tag: 'Ornate Cursive',
      fontBuilder: ({color, fontSize, fontWeight}) =>
          GoogleFonts.greatVibes(color: color, fontSize: fontSize, fontWeight: fontWeight),
      skewX: -0.10,
      letterSpacing: 0.8,
      fontWeight: FontWeight.w400,
      flourish: CalligraphyFlourishType.flowingLoop,
    ),
    SignatureStylePreset(
      number: 2,
      name: 'Executive Sweep',
      tag: 'Confident Bold',
      fontBuilder: ({color, fontSize, fontWeight}) =>
          GoogleFonts.dancingScript(color: color, fontSize: fontSize, fontWeight: fontWeight),
      skewX: -0.13,
      letterSpacing: 0.5,
      fontWeight: FontWeight.w700,
      flourish: CalligraphyFlourishType.executiveSweep,
    ),
    SignatureStylePreset(
      number: 3,
      name: 'Royal Quill',
      tag: 'Classic Formal',
      fontBuilder: ({color, fontSize, fontWeight}) =>
          GoogleFonts.alexBrush(color: color, fontSize: fontSize, fontWeight: fontWeight),
      skewX: -0.08,
      letterSpacing: 0.7,
      fontWeight: FontWeight.w400,
      flourish: CalligraphyFlourishType.royalQuill,
    ),
    SignatureStylePreset(
      number: 4,
      name: 'Minimalist Ink',
      tag: 'Fine Monoline',
      fontBuilder: ({color, fontSize, fontWeight}) =>
          GoogleFonts.sacramento(color: color, fontSize: fontSize, fontWeight: fontWeight),
      skewX: -0.14,
      letterSpacing: 1.0,
      fontWeight: FontWeight.w400,
      flourish: CalligraphyFlourishType.minimalistInk,
    ),
    SignatureStylePreset(
      number: 5,
      name: 'Monogram Crest',
      tag: 'Initial Seal',
      fontBuilder: ({color, fontSize, fontWeight}) =>
          GoogleFonts.arizonia(color: color, fontSize: fontSize, fontWeight: fontWeight),
      skewX: -0.10,
      letterSpacing: 0.6,
      fontWeight: FontWeight.w400,
      flourish: CalligraphyFlourishType.monogramCrest,
    ),
    SignatureStylePreset(
      number: 6,
      name: 'Studio Edge',
      tag: 'Rising Brush',
      fontBuilder: ({color, fontSize, fontWeight}) =>
          GoogleFonts.qwigley(color: color, fontSize: fontSize, fontWeight: fontWeight),
      skewX: -0.12,
      letterSpacing: 0.8,
      fontWeight: FontWeight.w400,
      flourish: CalligraphyFlourishType.studioEdge,
    ),
    SignatureStylePreset(
      number: 7,
      name: 'Signature Velvet',
      tag: 'Smooth Ribbon',
      fontBuilder: ({color, fontSize, fontWeight}) =>
          GoogleFonts.allura(color: color, fontSize: fontSize, fontWeight: fontWeight),
      skewX: -0.10,
      letterSpacing: 0.8,
      fontWeight: FontWeight.w400,
      flourish: CalligraphyFlourishType.ribbonTail,
    ),
    SignatureStylePreset(
      number: 8,
      name: 'Bold Founder',
      tag: 'Brush Stroke',
      fontBuilder: ({color, fontSize, fontWeight}) =>
          GoogleFonts.pacifico(color: color, fontSize: fontSize, fontWeight: fontWeight),
      skewX: -0.08,
      letterSpacing: 0.4,
      fontWeight: FontWeight.w400,
      flourish: CalligraphyFlourishType.doubleUnderline,
    ),
    SignatureStylePreset(
      number: 9,
      name: 'Lawyer’s Seal',
      tag: 'Sharp & Clean',
      fontBuilder: ({color, fontSize, fontWeight}) =>
          GoogleFonts.satisfy(color: color, fontSize: fontSize, fontWeight: fontWeight),
      skewX: -0.15,
      letterSpacing: 0.5,
      fontWeight: FontWeight.w400,
      flourish: CalligraphyFlourishType.ceoUnderline,
    ),
    SignatureStylePreset(
      number: 10,
      name: 'Daily Autograph',
      tag: 'Natural Hand',
      fontBuilder: ({color, fontSize, fontWeight}) =>
          GoogleFonts.caveat(color: color, fontSize: fontSize, fontWeight: fontWeight),
      skewX: -0.16,
      letterSpacing: 0.5,
      fontWeight: FontWeight.w600,
      flourish: CalligraphyFlourishType.minimalDot,
    ),
    SignatureStylePreset(
      number: 11,
      name: 'Dynamic Brush',
      tag: 'Power Slant',
      fontBuilder: ({color, fontSize, fontWeight}) =>
          GoogleFonts.kaushanScript(color: color, fontSize: fontSize, fontWeight: fontWeight),
      skewX: -0.14,
      letterSpacing: 0.4,
      fontWeight: FontWeight.w400,
      flourish: CalligraphyFlourishType.sharpSlash,
    ),
    SignatureStylePreset(
      number: 12,
      name: 'Retro Sign',
      tag: 'Vintage Loop',
      fontBuilder: ({color, fontSize, fontWeight}) =>
          GoogleFonts.yellowtail(color: color, fontSize: fontSize, fontWeight: fontWeight),
      skewX: -0.10,
      letterSpacing: 0.6,
      fontWeight: FontWeight.w400,
      flourish: CalligraphyFlourishType.lassoLoop,
    ),
    SignatureStylePreset(
      number: 13,
      name: 'Aristocrat',
      tag: 'High Calligraphy',
      fontBuilder: ({color, fontSize, fontWeight}) =>
          GoogleFonts.pinyonScript(color: color, fontSize: fontSize, fontWeight: fontWeight),
      skewX: -0.08,
      letterSpacing: 0.9,
      fontWeight: FontWeight.w400,
      flourish: CalligraphyFlourishType.quillCurve,
    ),
    SignatureStylePreset(
      number: 14,
      name: 'Velvet Wave',
      tag: 'Artistic Script',
      fontBuilder: ({color, fontSize, fontWeight}) =>
          GoogleFonts.rougeScript(color: color, fontSize: fontSize, fontWeight: fontWeight),
      skewX: -0.12,
      letterSpacing: 0.7,
      fontWeight: FontWeight.w400,
      flourish: CalligraphyFlourishType.waveStrike,
    ),
    SignatureStylePreset(
      number: 15,
      name: 'Modern Notary',
      tag: 'Steady Pen',
      fontBuilder: ({color, fontSize, fontWeight}) =>
          GoogleFonts.marckScript(color: color, fontSize: fontSize, fontWeight: fontWeight),
      skewX: -0.14,
      letterSpacing: 0.6,
      fontWeight: FontWeight.w400,
      flourish: CalligraphyFlourishType.heritageUnderline,
    ),
    SignatureStylePreset(
      number: 16,
      name: 'Milanese Fine',
      tag: 'Slanted Silk',
      fontBuilder: ({color, fontSize, fontWeight}) =>
          GoogleFonts.italianno(color: color, fontSize: fontSize, fontWeight: fontWeight),
      skewX: -0.10,
      letterSpacing: 1.0,
      fontWeight: FontWeight.w400,
      flourish: CalligraphyFlourishType.classicSwoosh,
    ),
    SignatureStylePreset(
      number: 17,
      name: 'CEO Initials',
      tag: 'Heritage Ink',
      fontBuilder: ({color, fontSize, fontWeight}) =>
          GoogleFonts.mrDeHaviland(color: color, fontSize: fontSize, fontWeight: fontWeight),
      skewX: -0.06,
      letterSpacing: 0.8,
      fontWeight: FontWeight.w400,
      flourish: CalligraphyFlourishType.elegantBracket,
    ),
    SignatureStylePreset(
      number: 18,
      name: 'Diplomat Feather',
      tag: 'Fine Feather',
      fontBuilder: ({color, fontSize, fontWeight}) =>
          GoogleFonts.herrVonMuellerhoff(color: color, fontSize: fontSize, fontWeight: fontWeight),
      skewX: -0.06,
      letterSpacing: 0.9,
      fontWeight: FontWeight.w400,
      flourish: CalligraphyFlourishType.risingTail,
    ),
    SignatureStylePreset(
      number: 19,
      name: 'Architect Hand',
      tag: 'Drafting Pen',
      fontBuilder: ({color, fontSize, fontWeight}) =>
          GoogleFonts.laBelleAurore(color: color, fontSize: fontSize, fontWeight: fontWeight),
      skewX: -0.12,
      letterSpacing: 0.7,
      fontWeight: FontWeight.w400,
      flourish: CalligraphyFlourishType.architectLine,
    ),
    SignatureStylePreset(
      number: 20,
      name: 'Rapid Pen',
      tag: 'Fast Autograph',
      fontBuilder: ({color, fontSize, fontWeight}) =>
          GoogleFonts.kristi(color: color, fontSize: fontSize, fontWeight: fontWeight),
      skewX: -0.16,
      letterSpacing: 0.8,
      fontWeight: FontWeight.w400,
      flourish: CalligraphyFlourishType.rapidStrike,
    ),
  ];

  Future<void> _saveAutoSignature() async {
    if (_isSaving) return;
    final text = _nameController.text.trim();
    if (text.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter a name for the auto signature!')),
      );
      return;
    }

    setState(() => _isSaving = true);

    final preset = _fontStyles[_selectedStyleIndex];
    final pngBytes = await renderCalligraphyToPngBytes(
      text: text,
      color: _selectedColor,
      preset: preset,
    );

    SignatureStore.instance.addSignature(
      '$text • ${preset.name}',
      'Auto-Generated',
      _selectedColor,
      [],
      galleryImageName: 'Auto_${preset.number}_${preset.name.replaceAll(' ', '_')}.png',
      pickedImageBytes: pngBytes,
    );

    if (!mounted) return;
    setState(() => _isSaving = false);

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('${preset.name} signature saved successfully! ✍️')),
    );

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => PreviewScreen(
          signature: SignatureStore.instance.signatures.first,
        ),
      ),
    );
  }

  @override
  void dispose() {
    _nameController.dispose();
    _entranceController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final activePreset = _fontStyles[_selectedStyleIndex];
    final currentInput = _nameController.text;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Auto-Signature Generator', style: TextStyle(color: Colors.black87, fontWeight: FontWeight.bold)),
        backgroundColor: Colors.white,
        elevation: 0.5,
        iconTheme: const IconThemeData(color: Colors.black87),
      ),
      body: SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Type your name & choose from ${_fontStyles.length} calligraphy signature styles:',
              style: const TextStyle(color: Colors.grey, fontSize: 13),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _nameController,
              decoration: InputDecoration(
                labelText: 'Full Name / Initials',
                filled: true,
                fillColor: Colors.white,
                prefixIcon: const Icon(Icons.text_format_rounded, color: Color(0xFF4F46E5)),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 20),

            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('Select Signature Style:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEEF2FF),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    '${_selectedStyleIndex + 1} / ${_fontStyles.length} Styles',
                    style: const TextStyle(
                      color: Color(0xFF4F46E5),
                      fontWeight: FontWeight.bold,
                      fontSize: 12,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),

            // Horizontal Scrollable 20 Calligraphy Signature Cards
            SizedBox(
              height: 132,
              child: ListView.builder(
                physics: const BouncingScrollPhysics(),
                scrollDirection: Axis.horizontal,
                itemCount: _fontStyles.length,
                itemBuilder: (context, index) {
                  final preset = _fontStyles[index];
                  final isSelected = _selectedStyleIndex == index;

                  return AnimatedBuilder(
                    animation: _entranceController,
                    builder: (context, child) {
                      final delay = (index * 0.03).clamp(0.0, 0.5);
                      final end = (delay + 0.5).clamp(0.0, 1.0);
                      final curve = CurvedAnimation(
                        parent: _entranceController,
                        curve: Interval(delay, end, curve: Curves.easeOutBack),
                      );
                      return Opacity(
                        opacity: curve.value.clamp(0.0, 1.0),
                        child: Transform.translate(
                          offset: Offset(24 * (1.0 - curve.value.clamp(0.0, 1.0)), 0),
                          child: child,
                        ),
                      );
                    },
                    child: GestureDetector(
                      onTap: () => setState(() => _selectedStyleIndex = index),
                      child: AnimatedScale(
                        scale: isSelected ? 1.03 : 0.98,
                        duration: const Duration(milliseconds: 180),
                        curve: Curves.easeOutCubic,
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 220),
                          width: 190,
                          margin: const EdgeInsets.only(right: 12),
                          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                          decoration: BoxDecoration(
                            color: isSelected ? const Color(0xFFEEF2FF) : Colors.white,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: isSelected ? const Color(0xFF4F46E5) : Colors.grey.shade300,
                              width: isSelected ? 2 : 1,
                            ),
                            boxShadow: isSelected
                                ? [
                              BoxShadow(
                                color: const Color(0xFF4F46E5).withOpacity(0.16),
                                blurRadius: 10,
                                offset: const Offset(0, 4),
                              ),
                            ]
                                : [],
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    '${preset.number.toString().padLeft(2, '0')}.',
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.bold,
                                      color: isSelected ? const Color(0xFF4F46E5) : Colors.grey.shade500,
                                    ),
                                  ),
                                  Text(
                                    preset.tag,
                                    style: TextStyle(fontSize: 9, color: Colors.grey.shade500),
                                  ),
                                ],
                              ),
                              Expanded(
                                child: SizedBox(
                                  width: double.infinity,
                                  child: CustomPaint(
                                    painter: CalligraphySignaturePainter(
                                      text: currentInput,
                                      preset: preset,
                                      color: _selectedColor,
                                      isThumbnail: true,
                                    ),
                                  ),
                                ),
                              ),
                              Text(
                                preset.name,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                                  color: isSelected ? const Color(0xFF4F46E5) : Colors.grey.shade800,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 24),

            // Large Live Calligraphy Preview Box with Smooth AnimatedSwitcher Transition
            Container(
              width: double.infinity,
              height: 200,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: _selectedColor.withOpacity(0.25), width: 1.5),
                boxShadow: const [BoxShadow(color: Colors.black12, blurRadius: 10, offset: Offset(0, 4))],
              ),
              child: Column(
                children: [
                  Expanded(
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 260),
                      transitionBuilder: (child, animation) {
                        return FadeTransition(
                          opacity: animation,
                          child: ScaleTransition(
                            scale: Tween<double>(begin: 0.92, end: 1.0).animate(
                              CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
                            ),
                            child: child,
                          ),
                        );
                      },
                      child: SizedBox(
                        key: ValueKey<String>('${_selectedStyleIndex}_${_selectedColor.value}_$currentInput'),
                        width: double.infinity,
                        height: double.infinity,
                        child: CustomPaint(
                          painter: CalligraphySignaturePainter(
                            text: currentInput,
                            preset: activePreset,
                            color: _selectedColor,
                            isThumbnail: false,
                          ),
                        ),
                      ),
                    ),
                  ),
                  Text(
                    'Style ${activePreset.number}: ${activePreset.name} • ${activePreset.tag}',
                    style: TextStyle(fontSize: 11, color: Colors.grey.shade500, fontWeight: FontWeight.w500),
                  ),
                  const SizedBox(height: 4),
                ],
              ),
            ),
            const SizedBox(height: 24),

            const Text('Ink Color:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: _palette.map((color) => _autoColorButton(color)).toList(),
            ),
            const SizedBox(height: 30),

            SizedBox(
              width: double.infinity,
              height: 52,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF4F46E5),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  elevation: 4,
                ),
                onPressed: _isSaving ? null : _saveAutoSignature,
                icon: _isSaving
                    ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                )
                    : const Icon(Icons.auto_awesome_rounded),
                label: Text(
                  _isSaving ? 'Saving...' : 'Save Auto-Generated Signature',
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _autoColorButton(Color color) {
    final isSelected = _selectedColor == color;
    return GestureDetector(
      onTap: () => setState(() => _selectedColor = color),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        width: isSelected ? 42 : 36,
        height: isSelected ? 42 : 36,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: Border.all(color: isSelected ? Colors.black87 : Colors.transparent, width: 3),
          boxShadow: isSelected ? [BoxShadow(color: color.withOpacity(0.4), blurRadius: 8, offset: const Offset(0, 3))] : [],
        ),
      ),
    );
  }
}

// Smooth Bézier Curve Vector Signature Painter
class DrawnStroke {
  final List<Offset> points;
  final Color color;
  final double width;
  final bool isLive;

  DrawnStroke({
    required this.points,
    required this.color,
    required this.width,
    this.isLive = false,
  });
}

class SignatureGridPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.grey.withOpacity(0.18)
      ..strokeWidth = 1.0;

    const double step = 32.0;
    for (double x = 0; x < size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    for (double y = 0; y < size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class FastSignaturePainter extends CustomPainter {
  final List<DrawnStroke> strokes;

  FastSignaturePainter({required this.strokes});

  @override
  void paint(Canvas canvas, Size size) {
    for (final stroke in strokes) {
      if (stroke.points.isEmpty) continue;

      final paint = Paint()
        ..color = stroke.color
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke.width;

      if (stroke.points.length == 1) {
        canvas.drawPoints(ui.PointMode.points, [stroke.points.first], paint);
      } else {
        final path = Path();
        path.moveTo(stroke.points.first.dx, stroke.points.first.dy);
        for (int i = 0; i < stroke.points.length - 1; i++) {
          final p0 = stroke.points[i];
          final p1 = stroke.points[i + 1];
          final midX = (p0.dx + p1.dx) / 2;
          final midY = (p0.dy + p1.dy) / 2;
          path.quadraticBezierTo(p0.dx, p0.dy, midX, midY);
        }
        canvas.drawPath(path, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant FastSignaturePainter oldDelegate) => true;
}

// ==========================================
// 10. MY SIGNATURES SCREEN (SEARCH & FILTER)
// ==========================================
class MySignaturesScreen extends StatefulWidget {
  const MySignaturesScreen({Key? key}) : super(key: key);

  @override
  State<MySignaturesScreen> createState() => _MySignaturesScreenState();
}

class _MySignaturesScreenState extends State<MySignaturesScreen> {
  String _selectedCategoryFilter = 'All';
  String _searchQuery = '';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('My Signatures', style: TextStyle(color: Colors.black87, fontWeight: FontWeight.bold)),
        backgroundColor: Colors.white,
        elevation: 0.5,
      ),
      body: ListenableBuilder(
        listenable: SignatureStore.instance,
        builder: (context, _) {
          var list = SignatureStore.instance.signatures;

          if (_selectedCategoryFilter != 'All') {
            list = list.where((sig) => sig.category == _selectedCategoryFilter).toList();
          }
          if (_searchQuery.trim().isNotEmpty) {
            list = list.where((sig) => sig.title.toLowerCase().contains(_searchQuery.trim().toLowerCase())).toList();
          }

          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: TextField(
                  onChanged: (val) => setState(() => _searchQuery = val),
                  decoration: InputDecoration(
                    hintText: 'Search signatures by title...',
                    prefixIcon: const Icon(Icons.search_rounded),
                    filled: true,
                    fillColor: Colors.white,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                  ),
                ),
              ),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: Row(
                  children: ['All', 'Official', 'Personal', 'Auto-Generated', 'Bank', 'Initials'].map((cat) {
                    final isSelected = _selectedCategoryFilter == cat;
                    return Padding(
                      padding: const EdgeInsets.only(right: 8.0),
                      child: FilterChip(
                        label: Text(cat),
                        selected: isSelected,
                        selectedColor: const Color(0xFF4F46E5),
                        labelStyle: TextStyle(color: isSelected ? Colors.white : Colors.black87, fontWeight: FontWeight.bold),
                        onSelected: (val) {
                          if (val) setState(() => _selectedCategoryFilter = cat);
                        },
                      ),
                    );
                  }).toList(),
                ),
              ),
              Expanded(
                child: list.isEmpty
                    ? Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.folder_open_rounded, size: 64, color: Colors.grey.shade400),
                      const SizedBox(height: 12),
                      Text('No signatures found', style: TextStyle(color: Colors.grey.shade600, fontSize: 16)),
                    ],
                  ),
                )
                    : ListView.builder(
                  physics: const BouncingScrollPhysics(),
                  padding: const EdgeInsets.all(16),
                  itemCount: list.length,
                  itemBuilder: (context, index) {
                    final sig = list[index];
                    return _buildSignatureCard(context, sig);
                  },
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildSignatureCard(BuildContext context, SavedSignature sig) {
    return GestureDetector(
      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (context) => PreviewScreen(signature: sig))),
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          boxShadow: const [
            BoxShadow(color: Colors.black12, blurRadius: 10, offset: Offset(0, 3)),
          ],
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Row(
                children: [
                  Container(
                    width: 54,
                    height: 54,
                    padding: sig.pickedImageBytes != null
                        ? const EdgeInsets.all(4)
                        : const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: sig.color.withOpacity(0.12),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: sig.pickedImageBytes != null
                        ? ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Image.memory(
                        sig.pickedImageBytes!,
                        fit: BoxFit.contain,
                      ),
                    )
                        : Icon(
                      sig.galleryImageName != null
                          ? Icons.image_search_rounded
                          : Icons.gesture_rounded,
                      color: sig.color,
                      size: 30,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          sig.title,
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${sig.date} • ${sig.category}',
                          style: TextStyle(color: Colors.grey.shade600, fontSize: 12),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            const Icon(Icons.arrow_forward_ios_rounded, size: 18, color: Colors.grey),
          ],
        ),
      ),
    );
  }
}

// ==========================================
// 11. SIGN PDF / IMAGE SCREEN (STAMP SIMULATOR)
// ==========================================
class SignImageScreen extends StatefulWidget {
  const SignImageScreen({Key? key}) : super(key: key);

  @override
  State<SignImageScreen> createState() => _SignImageScreenState();
}

class _SignImageScreenState extends State<SignImageScreen> {
  String _selectedFileName = 'Contract_Agreement.pdf';
  String _fileSize = '2.4 MB';

  void _pickFileFromGallery() {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (context) => Padding(
        padding: const EdgeInsets.all(20.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Upload Document / Picture from Gallery 🖼️', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            const SizedBox(height: 16),
            ListTile(
              leading: const Icon(Icons.picture_as_pdf, color: Colors.red),
              title: const Text('Contract_Agreement.pdf (2.4 MB)'),
              onTap: () {
                setState(() {
                  _selectedFileName = 'Contract_Agreement.pdf';
                  _fileSize = '2.4 MB';
                });
                Navigator.pop(context);
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Document uploaded from Gallery! 📄')));
              },
            ),
            ListTile(
              leading: const Icon(Icons.image, color: Colors.blue),
              title: const Text('Official_Stamp_Doc.png (850 KB)'),
              onTap: () {
                setState(() {
                  _selectedFileName = 'Official_Stamp_Doc.png';
                  _fileSize = '850 KB';
                });
                Navigator.pop(context);
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Image uploaded from Gallery! 🖼️')));
              },
            ),
            ListTile(
              leading: const Icon(Icons.photo_camera_back_outlined, color: Color(0xFF10B981)),
              title: const Text('Certificate_Photo_Scan.jpg (1.2 MB)'),
              onTap: () {
                setState(() {
                  _selectedFileName = 'Certificate_Photo_Scan.jpg';
                  _fileSize = '1.2 MB';
                });
                Navigator.pop(context);
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Photo uploaded from Gallery! 🖼️')));
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Sign PDF / Image', style: TextStyle(color: Colors.black87, fontWeight: FontWeight.bold)),
        backgroundColor: Colors.white,
        elevation: 0.5,
      ),
      body: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          children: [
            GestureDetector(
              onTap: _pickFileFromGallery,
              child: Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(18),
                  boxShadow: const [
                    BoxShadow(color: Colors.black12, blurRadius: 10, offset: Offset(0, 4)),
                  ],
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(color: const Color(0xFF4F46E5).withOpacity(0.1), borderRadius: BorderRadius.circular(14)),
                      child: const Icon(Icons.add_photo_alternate_rounded, color: Color(0xFF4F46E5), size: 36),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(_selectedFileName, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                          const SizedBox(height: 4),
                          Text('$_fileSize • Tap to pick from Gallery', style: TextStyle(color: Colors.grey.shade600, fontSize: 12)),
                        ],
                      ),
                    ),
                    const Icon(Icons.cloud_upload_rounded, color: Color(0xFF4F46E5)),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 20),

            Container(
              height: 220,
              width: double.infinity,
              decoration: BoxDecoration(
                color: Colors.grey.shade100,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: Colors.grey.shade300),
              ),
              child: Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.verified_user_rounded, size: 52, color: Color(0xFF4F46E5)),
                    const SizedBox(height: 12),
                    Text('Document Preview Ready for Stamping', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.grey.shade800)),
                    const SizedBox(height: 4),
                    Text('Tap below to apply your saved signature stamp', style: TextStyle(color: Colors.grey.shade600, fontSize: 12)),
                  ],
                ),
              ),
            ),
            const Spacer(),

            SizedBox(
              width: double.infinity,
              height: 52,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF4F46E5),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  elevation: 4,
                ),
                onPressed: () {
                  final sigs = SignatureStore.instance.signatures;
                  final sig = sigs.isNotEmpty
                      ? sigs.first
                      : SavedSignature(id: '0', title: 'Default Signature', date: 'Just now', category: 'Official', color: const Color(0xFF4F46E5));
                  Navigator.push(context, MaterialPageRoute(builder: (context) => PreviewScreen(signature: sig)));
                },
                icon: const Icon(Icons.verified_rounded),
                label: const Text('Save & Stamp Image', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ==========================================
// 12. PREVIEW & EXPORT SCREEN
// ==========================================
class PreviewScreen extends StatefulWidget {
  final SavedSignature signature;

  const PreviewScreen({Key? key, required this.signature}) : super(key: key);

  @override
  State<PreviewScreen> createState() => _PreviewScreenState();
}

class _PreviewScreenState extends State<PreviewScreen> {
  bool _isExporting = false;

  String _safeFileName() {
    final clean = widget.signature.title
        .replaceAll(RegExp(r'[^a-zA-Z0-9_\-]'), '_')
        .replaceAll(RegExp(r'_+'), '_');
    return '${clean}_${widget.signature.id}.png';
  }

  Future<Uint8List?> _exportSignaturePngBytes({bool whiteBackground = false}) async {
    final sig = widget.signature;

    if (sig.pickedImageBytes != null && !whiteBackground) {
      return sig.pickedImageBytes;
    }

    const double width = 900;
    const double height = 380;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);

    if (whiteBackground) {
      canvas.drawRect(
        const Rect.fromLTWH(0, 0, width, height),
        Paint()..color = Colors.white,
      );
    }

    if (sig.pickedImageBytes != null) {
      final codec = await ui.instantiateImageCodec(sig.pickedImageBytes!);
      final frame = await codec.getNextFrame();
      final img = frame.image;
      final src = Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble());
      final dst = Rect.fromLTWH(40, 20, width - 80, height - 40);
      canvas.drawImageRect(img, src, dst, Paint());
    } else if (sig.strokes.isNotEmpty) {
      canvas.save();
      canvas.scale(2.4, 1.45);
      FastSignaturePainter(strokes: sig.strokes).paint(canvas, const Size(375, 260));
      canvas.restore();
    } else {
      CalligraphySignaturePainter(
        text: sig.title,
        preset: _AutoSignatureScreenState._fontStyles.first,
        color: sig.color,
        isThumbnail: false,
      ).paint(canvas, const Size(width, height));
    }

    final picture = recorder.endRecording();
    final image = await picture.toImage(width.toInt(), height.toInt());
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    return byteData?.buffer.asUint8List();
  }

  Future<void> _shareViaPlatform(String platformName) async {
    Navigator.pop(context);
    if (_isExporting) return;
    setState(() => _isExporting = true);

    try {
      final bytes = await _exportSignaturePngBytes(whiteBackground: true);
      if (bytes == null) throw Exception('Could not generate signature PNG');

      final tempDir = await getTemporaryDirectory();
      final file = File('${tempDir.path}/${_safeFileName()}');
      await file.writeAsBytes(bytes);

      await Share.shareXFiles(
        [XFile(file.path, mimeType: 'image/png')],
        text: '${widget.signature.title} — Created with Signature Maker Pro',
        subject: widget.signature.title,
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Share failed for $platformName: $e'), backgroundColor: Colors.redAccent),
      );
    } finally {
      if (mounted) setState(() => _isExporting = false);
    }
  }

  void _showShareOptionsSheet() {
    final shareApps = [
      {'name': 'WhatsApp', 'icon': Icons.chat_rounded, 'color': const Color(0xFF25D366)},
      {'name': 'Facebook', 'icon': Icons.facebook_rounded, 'color': const Color(0xFF1877F2)},
      {'name': 'TikTok', 'icon': Icons.music_note_rounded, 'color': const Color(0xFF000000)},
      {'name': 'Instagram', 'icon': Icons.camera_alt_rounded, 'color': const Color(0xFFE4405F)},
      {'name': 'Email', 'icon': Icons.email_rounded, 'color': const Color(0xFFEA4335)},
      {'name': 'More Apps', 'icon': Icons.share_rounded, 'color': const Color(0xFF4F46E5)},
    ];

    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 42,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.grey.shade300,
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
            const SizedBox(height: 16),
            const Text(
              'Share Signature Via',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            Text(
              'Choose an app to share ${widget.signature.title} PNG',
              style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
            ),
            const SizedBox(height: 20),
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: shareApps.length,
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3,
                mainAxisSpacing: 14,
                crossAxisSpacing: 12,
                childAspectRatio: 1.05,
              ),
              itemBuilder: (context, index) {
                final app = shareApps[index];
                final Color appColor = app['color'] as Color;
                final String appName = app['name'] as String;
                final IconData appIcon = app['icon'] as IconData;

                return InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: () => _shareViaPlatform(appName),
                  child: Container(
                    decoration: BoxDecoration(
                      color: appColor.withOpacity(0.08),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: appColor.withOpacity(0.2)),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        CircleAvatar(
                          radius: 22,
                          backgroundColor: appColor,
                          child: Icon(appIcon, color: Colors.white, size: 22),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          appName,
                          style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _downloadPng() async {
    if (_isExporting) return;
    setState(() => _isExporting = true);

    try {
      final bytes = await _exportSignaturePngBytes(whiteBackground: false);
      if (bytes == null) throw Exception('Empty PNG data');

      Directory? targetDir;
      if (!kIsWeb && Platform.isWindows) {
        targetDir = await getDownloadsDirectory() ?? await getApplicationDocumentsDirectory();
      } else {
        targetDir = await getApplicationDocumentsDirectory();
      }

      final filePath = '${targetDir.path}/${_safeFileName()}';
      final file = File(filePath);
      await file.writeAsBytes(bytes);

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('PNG Downloaded: ${_safeFileName()}'),
          backgroundColor: Colors.green.shade700,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Download failed: $e'), backgroundColor: Colors.redAccent),
      );
    } finally {
      if (mounted) setState(() => _isExporting = false);
    }
  }

  Future<void> _saveToGalleryAndFinish() async {
    if (_isExporting) return;
    setState(() => _isExporting = true);

    try {
      final bytes = await _exportSignaturePngBytes(whiteBackground: true);
      if (bytes == null) throw Exception('Empty image data');

      if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
        await Gal.putImageBytes(bytes, name: _safeFileName().replaceAll('.png', ''));
      } else {
        final dir = await getDownloadsDirectory() ?? await getApplicationDocumentsDirectory();
        await File('${dir.path}/${_safeFileName()}').writeAsBytes(bytes);
      }

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('Saved picture to Gallery! 🎉'),
          backgroundColor: Colors.green.shade700,
        ),
      );
      Navigator.popUntil(context, (route) => route.isFirst);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not save to Gallery: $e'), backgroundColor: Colors.redAccent),
      );
    } finally {
      if (mounted) setState(() => _isExporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final signature = widget.signature;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Preview & Export', style: TextStyle(color: Colors.black87, fontWeight: FontWeight.bold)),
        backgroundColor: Colors.white,
        elevation: 0.5,
        iconTheme: const IconThemeData(color: Colors.black87),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.green.shade50,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Colors.green.shade200),
              ),
              child: Row(
                children: [
                  Icon(Icons.check_circle_rounded, color: Colors.green.shade700, size: 28),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Signature Processed Successfully!',
                      style: TextStyle(color: Colors.green.shade800, fontWeight: FontWeight.bold, fontSize: 15),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),

            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(28),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(22),
                boxShadow: const [
                  BoxShadow(color: Colors.black12, blurRadius: 16, offset: Offset(0, 6)),
                ],
              ),
              child: Column(
                children: [
                  if (signature.pickedImageBytes != null) ...[
                    ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: Image.memory(
                        signature.pickedImageBytes!,
                        height: 140,
                        fit: BoxFit.contain,
                      ),
                    ),
                    if (signature.galleryImageName != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        signature.galleryImageName!,
                        style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.grey, fontSize: 12),
                      ),
                    ],
                  ] else if (signature.galleryImageName != null) ...[
                    Icon(Icons.image_search_rounded, size: 72, color: signature.color),
                    const SizedBox(height: 8),
                    Text(signature.galleryImageName!, style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.grey)),
                  ] else if (signature.strokes.isNotEmpty) ...[
                    SizedBox(
                      height: 120,
                      width: double.infinity,
                      child: CustomPaint(
                        painter: FastSignaturePainter(strokes: signature.strokes),
                      ),
                    ),
                  ] else ...[
                    Icon(Icons.gesture_rounded, size: 80, color: signature.color),
                  ],
                  const SizedBox(height: 16),
                  Text(
                    signature.title,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 20),
                  ),
                  const SizedBox(height: 4),
                  Text('${signature.category} • Created ${signature.date}', style: TextStyle(color: Colors.grey.shade600, fontSize: 13)),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // Official Certificate Timestamp & Secure Watermark Stamp
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFFEEF2FF),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFF4F46E5).withOpacity(0.3), width: 1.5),
              ),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: const BoxDecoration(color: Color(0xFF4F46E5), shape: BoxShape.circle),
                    child: const Icon(Icons.verified_rounded, color: Colors.white, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Official Digital Watermark Stamp 🛡️', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF4F46E5))),
                        const SizedBox(height: 2),
                        Text('ID: ${signature.id} • SHA-256 Verified Seal', style: TextStyle(color: Colors.grey.shade700, fontSize: 11)),
                        Text('Generated by ${AuthStore.instance.currentUser?.name ?? "Authorized User"}', style: TextStyle(color: Colors.grey.shade600, fontSize: 11)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),

            Row(
              children: [
                Expanded(
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF4F46E5).withOpacity(0.12),
                      foregroundColor: const Color(0xFF4F46E5),
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    ),
                    onPressed: _isExporting ? null : _showShareOptionsSheet,
                    icon: const Icon(Icons.share_rounded),
                    label: const Text('Share'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF4F46E5).withOpacity(0.12),
                      foregroundColor: const Color(0xFF4F46E5),
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    ),
                    onPressed: _isExporting ? null : _downloadPng,
                    icon: const Icon(Icons.download_rounded),
                    label: const Text('Download PNG'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),

            SizedBox(
              width: double.infinity,
              height: 52,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF4F46E5),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  elevation: 4,
                ),
                onPressed: _isExporting ? null : _saveToGalleryAndFinish,
                child: _isExporting
                    ? const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2.5),
                )
                    : const Text('Save Picture to Gallery & Finish', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ==========================================
// 13. ADVANCED SIGNATURE SCREEN (DRAW, SAVE PNG & SHARE PNG)
// ==========================================
class _AdvStroke {
  final List<Offset> points;
  final Color color;
  final double width;

  _AdvStroke({
    required this.points,
    required this.color,
    required this.width,
  });
}

class AdvancedSignatureScreen extends StatefulWidget {
  const AdvancedSignatureScreen({Key? key}) : super(key: key);

  @override
  State<AdvancedSignatureScreen> createState() => _AdvancedSignatureScreenState();
}

class _AdvancedSignatureScreenState extends State<AdvancedSignatureScreen> {
  final GlobalKey _canvasKey = GlobalKey();
  final List<_AdvStroke> _strokes = [];
  List<Offset> _currentPoints = [];

  Color _selectedColor = Colors.black;
  double _strokeWidth = 3.0;
  bool _transparentBackground = true;
  bool _isProcessing = false;

  final List<Color> _inkColors = const [
    Colors.black,
    Color(0xFF1565C0),
    Color(0xFFD32F2F),
    Color(0xFF2E7D32),
    Color(0xFF6A1B9A),
  ];

  void _undo() {
    if (_strokes.isEmpty) return;
    setState(() {
      _strokes.removeLast();
    });
  }

  void _clear() {
    setState(() {
      _strokes.clear();
      _currentPoints = [];
    });
  }

  Future<Uint8List?> _captureSignaturePng() async {
    if (_strokes.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please draw a signature first!')),
      );
      return null;
    }

    final boundary =
    _canvasKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null) return null;

    final ui.Image image = await boundary.toImage(pixelRatio: 3.0);
    final ByteData? byteData =
    await image.toByteData(format: ui.ImageByteFormat.png);
    return byteData?.buffer.asUint8List();
  }

  Future<void> _savePng() async {
    if (_isProcessing) return;
    setState(() => _isProcessing = true);

    try {
      final bytes = await _captureSignaturePng();
      if (bytes == null) return;

      final fileName = 'Signature_${DateTime.now().millisecondsSinceEpoch}';

      if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
        await Gal.putImageBytes(bytes, name: fileName);
      } else {
        final dir =
            await getDownloadsDirectory() ?? await getApplicationDocumentsDirectory();
        final file = File('${dir.path}/$fileName.png');
        await file.writeAsBytes(bytes);
      }

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _transparentBackground
                ? 'Transparent PNG saved to Gallery!'
                : 'PNG saved to Gallery!',
          ),
          backgroundColor: Colors.green.shade700,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not save PNG: $e'),
          backgroundColor: Colors.redAccent,
        ),
      );
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  Future<void> _sharePng() async {
    if (_isProcessing) return;
    setState(() => _isProcessing = true);

    try {
      final bytes = await _captureSignaturePng();
      if (bytes == null) return;

      final tempDir = await getTemporaryDirectory();
      final file = File(
        '${tempDir.path}/Signature_${DateTime.now().millisecondsSinceEpoch}.png',
      );
      await file.writeAsBytes(bytes);

      await Share.shareXFiles(
        [XFile(file.path, mimeType: 'image/png')],
        text: 'Created with Signature Maker Pro',
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not share PNG: $e'),
          backgroundColor: Colors.redAccent,
        ),
      );
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF6F6FA),
      appBar: AppBar(
        backgroundColor: const Color(0xFFF6F6FA),
        elevation: 0,
        foregroundColor: Colors.black87,
        title: const Text(
          'Create Signature',
          style: TextStyle(fontWeight: FontWeight.w600, fontSize: 20),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.undo_rounded),
            tooltip: 'Undo',
            onPressed: _undo,
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline_rounded),
            tooltip: 'Clear',
            onPressed: _clear,
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
        child: Column(
          children: [
            // Signature Drawing Canvas
            Expanded(
              child: Container(
                width: double.infinity,
                decoration: BoxDecoration(
                  color: const Color(0xFFF5F5F3),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: Colors.grey.shade400, width: 1.2),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(17),
                  child: RepaintBoundary(
                    key: _canvasKey,
                    child: Container(
                      color: _transparentBackground
                          ? Colors.transparent
                          : Colors.white,
                      child: GestureDetector(
                        onPanStart: (details) {
                          setState(() {
                            _currentPoints = [details.localPosition];
                            _strokes.add(
                              _AdvStroke(
                                points: _currentPoints,
                                color: _selectedColor,
                                width: _strokeWidth,
                              ),
                            );
                          });
                        },
                        onPanUpdate: (details) {
                          setState(() {
                            _currentPoints.add(details.localPosition);
                          });
                        },
                        onPanEnd: (_) {
                          _currentPoints = [];
                        },
                        child: CustomPaint(
                          painter: _AdvSignaturePainter(strokes: _strokes),
                          size: Size.infinite,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 18),

            // Ink Color Selector
            Row(
              children: [
                const Text(
                  'Ink Color:',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                ),
                const SizedBox(width: 14),
                ..._inkColors.map((color) {
                  final isSelected = _selectedColor == color;
                  return GestureDetector(
                    onTap: () => setState(() => _selectedColor = color),
                    child: Container(
                      margin: const EdgeInsets.only(right: 12),
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: color,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: isSelected
                              ? const Color(0xFFF59E0B)
                              : Colors.transparent,
                          width: 3,
                        ),
                      ),
                    ),
                  );
                }),
              ],
            ),
            const SizedBox(height: 14),

            // Thickness Slider
            Row(
              children: [
                const Text(
                  'Thickness:',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                ),
                Expanded(
                  child: Slider(
                    value: _strokeWidth,
                    min: 1.0,
                    max: 10.0,
                    activeColor: const Color(0xFF4F46E5),
                    onChanged: (val) => setState(() => _strokeWidth = val),
                  ),
                ),
                Text(
                  '${_strokeWidth.toStringAsFixed(1)} px',
                  style: const TextStyle(fontWeight: FontWeight.w500),
                ),
              ],
            ),

            // Transparent Background Toggle
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text(
                'Transparent Background (PNG)',
                style: TextStyle(fontWeight: FontWeight.w500, fontSize: 15),
              ),
              subtitle: const Text(
                'Document par lagane ke liye best',
                style: TextStyle(fontSize: 12, color: Colors.black54),
              ),
              activeColor: const Color(0xFF4F46E5),
              value: _transparentBackground,
              onChanged: (val) => setState(() => _transparentBackground = val),
            ),
            const SizedBox(height: 12),

            // Save PNG & Share PNG Buttons
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF4F46E5),
                      side: BorderSide(color: Colors.grey.shade400),
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(30),
                      ),
                    ),
                    onPressed: _isProcessing ? null : _savePng,
                    icon: const Icon(Icons.download_rounded),
                    label: Text(
                      _isProcessing ? 'Saving...' : 'Save PNG',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.white,
                      foregroundColor: const Color(0xFF4F46E5),
                      elevation: 1,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(30),
                      ),
                    ),
                    onPressed: _isProcessing ? null : _sharePng,
                    icon: const Icon(Icons.share_rounded),
                    label: const Text(
                      'Share PNG',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _AdvSignaturePainter extends CustomPainter {
  final List<_AdvStroke> strokes;

  _AdvSignaturePainter({required this.strokes});

  @override
  void paint(Canvas canvas, Size size) {
    for (final stroke in strokes) {
      if (stroke.points.isEmpty) continue;
      final paint = Paint()
        ..color = stroke.color
        ..strokeWidth = stroke.width
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;

      if (stroke.points.length == 1) {
        canvas.drawPoints(ui.PointMode.points, stroke.points, paint);
      } else {
        final path = Path()
          ..moveTo(stroke.points.first.dx, stroke.points.first.dy);
        for (int i = 0; i < stroke.points.length - 1; i++) {
          final p0 = stroke.points[i];
          final p1 = stroke.points[i + 1];
          path.quadraticBezierTo(
            p0.dx,
            p0.dy,
            (p0.dx + p1.dx) / 2,
            (p0.dy + p1.dy) / 2,
          );
        }
        canvas.drawPath(path, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _AdvSignaturePainter oldDelegate) => true;
}