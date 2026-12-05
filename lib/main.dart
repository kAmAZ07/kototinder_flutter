import 'package:flutter/material.dart';

import 'cat_api.dart';
import 'home_screen.dart';

void main() => runApp(const KototinderApp());

class KototinderApp extends StatelessWidget {
  const KototinderApp({super.key, this.api});

  final CatApi? api;

  @override
  Widget build(BuildContext context) {
    final colors = ColorScheme.fromSeed(seedColor: const Color(0xFFA2304B))
        .copyWith(
          primary: const Color(0xFF962D48),
          surface: const Color(0xFFFFF8F3),
          onSurface: const Color(0xFF2C1C29),
          secondaryContainer: const Color(0xFFFFDDD2),
        );

    return MaterialApp(
      title: 'Кототиндер',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: colors,
        scaffoldBackgroundColor: colors.surface,
        navigationBarTheme: NavigationBarThemeData(
          backgroundColor: colors.surface,
          indicatorColor: colors.secondaryContainer,
        ),
      ),
      home: HomeScreen(api: api),
    );
  }
}
