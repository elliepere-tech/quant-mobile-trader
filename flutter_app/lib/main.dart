import 'package:flutter/material.dart';

import 'screens/trading_home_screen.dart';

void main() {
  runApp(const QuantMobileTraderApp());
}

class QuantMobileTraderApp extends StatelessWidget {
  const QuantMobileTraderApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'QuantMobile 模拟交易客户端',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF0B0E17),
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFF131722),
          elevation: 0,
        ),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF2962FF),
          secondary: Color(0xFF4FC3F7),
          surface: Color(0xFF131722),
        ),
      ),
      home: const TradingHomeScreen(),
    );
  }
}
