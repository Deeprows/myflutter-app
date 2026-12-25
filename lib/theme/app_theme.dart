import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/settings_service.dart';
import '../services/remote_config.dart';

/// One complete colour set. `accent` is the brand colour (used where the
/// code says `Ui.red`), `accentSoft` its lighter companion.
class Palette {
  final String name;
  final String tagline;
  final Color bg;
  final Color panel;
  final Color card;
  final Color cardDeep;
  final Color accent;
  final Color accentSoft;
  final Color muted;
  final Color dim;
  final Color line;
  final Color green;

  /// Text / icon colour on top of [accent] (dark for light accents).
  final Color onAccent;

  /// Main text / icon colour on the app background (white on dark themes,
  /// near-black on light ones).
  final Color text;

  /// True for light (white background) themes.
  final bool isLight;

  /// Big faint mark drawn over the whole app while this theme is selected
  /// (null = none). Used by the football-icon themes.
  final String? watermark;

  /// Faint black-and-white jersey stripes over the whole app.
  final bool stripes;

  /// Colour of those stripes (white for CR7, celeste for Messi).
  final Color stripeColor;

  /// Optional picture (an asset path) drawn faintly at the bottom of the
  /// screen. Nothing is shown when the file is missing.
  final String? backdropAsset;

  /// Enables the app-wide Christmas lights and snowfall decoration.
  final bool christmas;

  const Palette({
    required this.name,
    required this.tagline,
    required this.bg,
    required this.panel,
    required this.card,
    required this.cardDeep,
    required this.accent,
    required this.accentSoft,
    required this.muted,
    required this.dim,
    this.line = const Color(0x1FFFFFFF),
    this.green = const Color(0xFF22E07A),
    this.onAccent = Colors.white,
    this.text = Colors.white,
    this.isLight = false,
    this.watermark,
    this.stripes = false,
    this.stripeColor = Colors.white,
    this.backdropAsset,
    this.christmas = false,
  });
}

class Palettes {
  /// The original Deeprowss look: red on near-black.
  static const red = Palette(
    name: 'Deeprowss Red',
    tagline: 'Classic red on midnight black',
    bg: Color(0xFF080B10),
    panel: Color(0xFF0F131A),
    card: Color(0xFF11151C),
    cardDeep: Color(0xFF0B0E14),
    accent: Color(0xFFFF1744),
    accentSoft: Color(0xFFFF637D),
    muted: Color(0xFFAEB6C3),
    dim: Color(0xFF777E89),
  );

  static const ocean = Palette(
    name: 'Ocean Blue',
    tagline: 'Deep navy with electric blue',
    bg: Color(0xFF050B16),
    panel: Color(0xFF0B1527),
    card: Color(0xFF0E1B30),
    cardDeep: Color(0xFF08111F),
    accent: Color(0xFF2979FF),
    accentSoft: Color(0xFF7FB0FF),
    muted: Color(0xFFA7B8D0),
    dim: Color(0xFF6C7F9A),
  );

  static const emerald = Palette(
    name: 'Emerald Pitch',
    tagline: 'Stadium green with a fresh glow',
    bg: Color(0xFF040C08),
    panel: Color(0xFF0A1710),
    card: Color(0xFF0D1D14),
    cardDeep: Color(0xFF07130D),
    accent: Color(0xFF00A86B),
    accentSoft: Color(0xFF4FDDA6),
    muted: Color(0xFFAAC0B3),
    dim: Color(0xFF72877B),
  );

  static const rose = Palette(
    name: 'Rose',
    tagline: 'Soft pink glow on deep plum',
    bg: Color(0xFF12060E),
    panel: Color(0xFF1B0C16),
    card: Color(0xFF211019),
    cardDeep: Color(0xFF160912),
    accent: Color(0xFFFF4D8D),
    accentSoft: Color(0xFFFF9EC4),
    muted: Color(0xFFD1B3C2),
    dim: Color(0xFF93707F),
  );

  /// Argentina sky-blue with a touch of the golden sun.
  static const messi = Palette(
    name: 'Messi 10',
    tagline: 'Celeste sky blue, the Albiceleste spirit',
    bg: Color(0xFF060F1A),
    panel: Color(0xFF0C1A2A),
    card: Color(0xFF102235),
    cardDeep: Color(0xFF09141F),
    accent: Color(0xFF6CB4EE),
    accentSoft: Color(0xFFF6C85F),
    muted: Color(0xFFB4C6D8),
    dim: Color(0xFF74899E),
    onAccent: Color(0xFF06121E),
    watermark: 'MESSI 10',
    backdropAsset: 'assets/themes/messi.png',
  );

  /// Black-and-white striped jersey look with CR7 gold.
  static const cr7 = Palette(
    name: 'CR7',
    tagline: 'Jet black with champion gold',
    bg: Color(0xFF050505),
    panel: Color(0xFF0F0F0F),
    card: Color(0xFF171717),
    cardDeep: Color(0xFF0B0B0B),
    accent: Color(0xFFFFC62B),
    accentSoft: Color(0xFFF2F2F2),
    muted: Color(0xFFC9C9C9),
    dim: Color(0xFF7E7E7E),
    onAccent: Color(0xFF1A0C00),
    watermark: 'CR7',
    backdropAsset: 'assets/themes/cr7.png',
  );

  /// Clean white Facebook-style look: light grey feed background, white
  /// cards, Facebook blue accent.
  static const christmas = Palette(
    name: 'Christmas',
    tagline: 'Festive evergreen, cranberry red and warm gold',
    bg: Color(0xFF07130F),
    panel: Color(0xFF0D1D17),
    card: Color(0xFF11251C),
    cardDeep: Color(0xFF091710),
    accent: Color(0xFFC6283D),
    accentSoft: Color(0xFFFFD166),
    muted: Color(0xFFC2D5C9),
    dim: Color(0xFF82998B),
    line: Color(0x334FD69A),
    green: Color(0xFF35C77A),
    christmas: true,
  );

  static const facebook = Palette(
    name: 'Facebook White',
    tagline: 'Clean white cards with classic blue',
    bg: Color(0xFFF0F2F5),
    panel: Color(0xFFFFFFFF),
    card: Color(0xFFFFFFFF),
    cardDeep: Color(0xFFF0F2F5),
    accent: Color(0xFF1877F2),
    accentSoft: Color(0xFF2D88FF),
    muted: Color(0xFF65676B),
    dim: Color(0xFF8A8D91),
    line: Color(0xFFCED0D4),
    green: Color(0xFF31A24C),
    onAccent: Colors.white,
    text: Color(0xFF050505),
    isLight: true,
  );

  static const all = [red, ocean, emerald, rose, messi, cr7, facebook, christmas];

  /// Theme used until the user picks another one.
  static const defaultIndex = 5; // CR7
}

/// Design tokens. Values follow the active [Palette], so they are getters.
class Ui {
  static Palette palette = Palettes.cr7;

  static Color get bg => palette.bg;
  static Color get panel => palette.panel;
  static Color get card => palette.card;
  static Color get cardDeep => palette.cardDeep;
  static Color get red => palette.accent;
  static Color get redSoft => palette.accentSoft;
  static Color get muted => palette.muted;
  static Color get dim => palette.dim;
  static Color get line => palette.line;
  static Color get green => palette.green;
  static Color get text => palette.text;
  static bool get isLight => palette.isLight;

  /// Colour of unselected bottom-bar icons and labels (darker on light
  /// themes so they stay bold and readable).
  static Color get navOff => palette.isLight ? palette.muted : palette.dim;
  static double radius = 16.0;
}

/// Holds the selected theme, saves it, and repaints the whole app when it
/// changes (without losing the current screen).
class ThemeController {
  static final ValueNotifier<int> index = ValueNotifier<int>(Palettes.defaultIndex);
  static Timer? _seasonEndTimer;
  static int _selectedIndex = Palettes.defaultIndex;

  /// Christmas is the scheduled default from 1 December 2026 through
  /// 10 January 2027 (device-local time), then automatically returns to CR7.
  static final DateTime _christmasStart = DateTime(2026, 12, 1);
  static final DateTime _christmasEnd = DateTime(2027, 1, 11);

  static Future<void> load() async {
    final now = DateTime.now();
    final scheduled = await Settings.christmasScheduleActive();
    final manuallySelected = await Settings.themeManuallySelected();
    final inChristmasWindow =
        !now.isBefore(_christmasStart) && now.isBefore(_christmasEnd);

    // Seasonal Christmas is only the default. A user's explicit theme choice
    // always takes priority and must survive app restarts.
    if (inChristmasWindow && !manuallySelected) {
      final christmasIndex = _indexOf(Palettes.christmas);
      _apply(christmasIndex);
      await Settings.setThemeIndex(christmasIndex);
      await Settings.setChristmasScheduleActive(true);
      _scheduleChristmasEnd();
      return;
    }

    if (scheduled && !now.isBefore(_christmasEnd) && !manuallySelected) {
      final cr7Index = _indexOf(Palettes.cr7);
      _apply(cr7Index);
      await Settings.setThemeIndex(cr7Index);
      await Settings.setChristmasScheduleActive(false);
      return;
    }

    _seasonEndTimer?.cancel();
    _seasonEndTimer = null;
    final i = await Settings.themeIndex(Palettes.defaultIndex);
    _apply(i.clamp(0, Palettes.all.length - 1));
  }

  static int _indexOf(Palette palette) =>
      Palettes.all.indexWhere((p) => p.name == palette.name);

  static void _scheduleChristmasEnd() {
    _seasonEndTimer?.cancel();
    final now = DateTime.now();
    final remaining = _christmasEnd.difference(now);
    if (remaining.isNegative || remaining == Duration.zero) {
      _switchToCr7();
      return;
    }
    _seasonEndTimer = Timer(remaining, _switchToCr7);
  }

  static Future<void> _switchToCr7() async {
    // Do not override a theme the user selected while the seasonal timer ran.
    if (await Settings.themeManuallySelected()) {
      _seasonEndTimer?.cancel();
      _seasonEndTimer = null;
      return;
    }
    final i = _indexOf(Palettes.cr7);
    _apply(i);
    await Settings.setThemeIndex(i);
    await Settings.setChristmasScheduleActive(false);
    _seasonEndTimer?.cancel();
    _seasonEndTimer = null;
  }

  static void _apply(int i) {
    _selectedIndex = i.clamp(0, Palettes.all.length - 1);
    final base = Palettes.all[_selectedIndex];
    final remote = RemoteConfig.instance;
    Ui.radius = remote.designEnabled ? remote.designRadius : 16.0;
    final paletteName = remote.designEnabled ? remote.designPalette.trim().toLowerCase() : '';
    Palette? named;
    for (final item in Palettes.all) { if (item.name.toLowerCase() == paletteName) { named = item; break; } }
    final source = named ?? base;
    final colors = remote.designEnabled ? remote.designColors : const <String, dynamic>{};
    Color color(String key, Color fallback) {
      final raw = colors[key];
      if (raw is! String) return fallback;
      var value = raw.trim().replaceFirst('#', '');
      if (value.length == 6) value = 'FF$value';
      if (value.length != 8) return fallback;
      final parsed = int.tryParse(value, radix: 16);
      return parsed == null ? fallback : Color(parsed);
    }
    Ui.palette = Palette(
      name: source.name, tagline: source.tagline,
      bg: color('background', source.bg), panel: color('panel', source.panel),
      card: color('card', source.card), cardDeep: color('cardDeep', source.cardDeep),
      accent: color('accent', source.accent), accentSoft: color('accentSoft', source.accentSoft),
      muted: color('muted', source.muted), dim: color('dim', source.dim),
      line: color('line', source.line), green: color('green', source.green),
      onAccent: color('onAccent', source.onAccent), text: color('text', source.text),
      isLight: colors['isLight'] is bool ? colors['isLight'] as bool : source.isLight,
      watermark: source.watermark, stripes: source.stripes, stripeColor: source.stripeColor,
      backdropAsset: source.backdropAsset, christmas: source.christmas,
    );
    index.value = _selectedIndex;
    final icons = Ui.isLight ? Brightness.dark : Brightness.light;
    SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: icons,
      statusBarBrightness: Ui.isLight ? Brightness.light : Brightness.dark,
      systemNavigationBarColor: Ui.panel,
      systemNavigationBarIconBrightness: icons,
    ));
  }

  static void applyRemoteDesign() {
    _apply(_selectedIndex);
    // The palette is read directly by many widgets; force those widgets to
    // rebuild even when the selected palette index itself has not changed.
    final root = WidgetsBinding.instance.rootElement;
    if (root == null) return;
    void mark(Element element) {
      element.markNeedsBuild();
      element.visitChildren(mark);
    }
    root.visitChildren(mark);
  }

  static Future<void> set(int i) async {
    _apply(i);
    await Settings.setThemeIndex(i);
    await Settings.setThemeManuallySelected(true);
    // Many widgets read Ui.* directly, so mark every element for rebuild.
    final root = WidgetsBinding.instance.rootElement;
    if (root == null) return;
    void mark(Element e) {
      e.markNeedsBuild();
      e.visitChildren(mark);
    }

    root.visitChildren(mark);
  }
}

ThemeData buildTheme() {
  final light = Ui.isLight;
  final scheme = light
      ? ColorScheme.light(
          primary: Ui.red,
          onPrimary: Ui.palette.onAccent,
          secondary: Ui.redSoft,
          surface: Ui.panel,
          onSurface: Ui.text,
          error: const Color(0xFFE41E3F),
        )
      : ColorScheme.dark(
          primary: Ui.red,
          onPrimary: Ui.palette.onAccent,
          secondary: Ui.redSoft,
          surface: Ui.panel,
          onSurface: Ui.text,
          error: Ui.red,
        );

  final radius = BorderRadius.circular(Ui.radius);
  final outline = OutlineInputBorder(
    borderRadius: BorderRadius.circular(Ui.radius),
    borderSide: BorderSide(color: Ui.line),
  );
  final focusedOutline = OutlineInputBorder(
    borderRadius: BorderRadius.circular(14),
    borderSide: BorderSide(color: Ui.red, width: 1.5),
  );

  return ThemeData(
    useMaterial3: true,
    brightness: light ? Brightness.light : Brightness.dark,
    colorScheme: scheme,
    scaffoldBackgroundColor: Ui.bg,
    canvasColor: Ui.panel,
    cardColor: Ui.card,
    // Keep framework surfaces tied to the active palette, including light themes.
    applyElevationOverlayColor: !light,
    iconTheme: IconThemeData(color: Ui.text),
    primaryIconTheme: IconThemeData(color: Ui.text),
    splashFactory: InkRipple.splashFactory,
    dividerColor: Ui.line,
    dividerTheme: DividerThemeData(
      color: Ui.line,
      thickness: 1,
      space: 1,
    ),
    visualDensity: VisualDensity.standard,
    materialTapTargetSize: MaterialTapTargetSize.padded,
    textTheme: TextTheme(
      displayLarge: TextStyle(color: Ui.text, fontWeight: FontWeight.w800, letterSpacing: -1.2),
      displayMedium: TextStyle(color: Ui.text, fontWeight: FontWeight.w800, letterSpacing: -.8),
      headlineLarge: TextStyle(color: Ui.text, fontWeight: FontWeight.w800, letterSpacing: -.5),
      headlineMedium: TextStyle(color: Ui.text, fontWeight: FontWeight.w800),
      titleLarge: TextStyle(color: Ui.text, fontWeight: FontWeight.w800, letterSpacing: -.2),
      titleMedium: TextStyle(color: Ui.text, fontWeight: FontWeight.w700),
      titleSmall: TextStyle(color: Ui.text, fontWeight: FontWeight.w700),
      bodyLarge: TextStyle(color: Ui.text, height: 1.4),
      bodyMedium: TextStyle(color: Ui.text, height: 1.4),
      bodySmall: TextStyle(color: Ui.muted, height: 1.35),
      labelLarge: TextStyle(color: Ui.text, fontWeight: FontWeight.w700),
      labelMedium: TextStyle(color: Ui.muted, fontWeight: FontWeight.w600),
      labelSmall: TextStyle(color: Ui.muted, fontWeight: FontWeight.w600),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: light ? Ui.panel : Ui.bg,
      foregroundColor: Ui.text,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
        color: Ui.text,
        fontSize: 18,
        fontWeight: FontWeight.w800,
        letterSpacing: -.25,
      ),
      iconTheme: IconThemeData(color: Ui.text, size: 22),
    ),
    cardTheme: CardThemeData(
      color: Ui.card,
      surfaceTintColor: Colors.transparent,
      shadowColor: Colors.black.withValues(alpha: light ? .07 : .28),
      elevation: light ? 1 : 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(color: Ui.line, width: 1),
      ),
    ),
    expansionTileTheme: ExpansionTileThemeData(
      backgroundColor: Ui.card,
      collapsedBackgroundColor: Ui.card,
      textColor: Ui.text,
      collapsedTextColor: Ui.text,
      iconColor: Ui.muted,
      collapsedIconColor: Ui.muted,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(color: Ui.line),
      ),
      collapsedShape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(color: Ui.line),
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: Ui.red,
        foregroundColor: Ui.palette.onAccent,
        disabledBackgroundColor: Ui.red.withValues(alpha: .35),
        disabledForegroundColor: Ui.palette.onAccent.withValues(alpha: .65),
        elevation: 0,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
        minimumSize: const Size(44, 44),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
        textStyle: const TextStyle(fontWeight: FontWeight.w800, letterSpacing: .1),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: Ui.text,
        side: BorderSide(color: Ui.line),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        minimumSize: const Size(44, 44),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
        textStyle: const TextStyle(fontWeight: FontWeight.w700),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: Ui.red,
        textStyle: const TextStyle(fontWeight: FontWeight.w700),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        foregroundColor: Ui.text,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: light ? Ui.cardDeep : Ui.card,
      contentPadding: const EdgeInsets.symmetric(horizontal: 15, vertical: 14),
      hintStyle: TextStyle(color: Ui.dim, fontSize: 14),
      labelStyle: TextStyle(color: Ui.muted),
      prefixIconColor: Ui.muted,
      suffixIconColor: Ui.muted,
      border: outline,
      enabledBorder: outline,
      focusedBorder: focusedOutline,
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: Color(0xFFE5484D)),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: Color(0xFFE5484D), width: 1.5),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: Ui.card,
      selectedColor: Ui.red.withValues(alpha: .16),
      disabledColor: Ui.cardDeep,
      secondarySelectedColor: Ui.red.withValues(alpha: .16),
      labelStyle: TextStyle(color: Ui.text, fontWeight: FontWeight.w600),
      secondaryLabelStyle: TextStyle(color: Ui.red, fontWeight: FontWeight.w700),
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      side: BorderSide(color: Ui.line),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
    ),
    tabBarTheme: TabBarThemeData(
      labelColor: Ui.red,
      unselectedLabelColor: Ui.navOff,
      labelStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
      unselectedLabelStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
      indicatorColor: Ui.red,
      dividerColor: Ui.line,
      indicatorSize: TabBarIndicatorSize.label,
    ),
    listTileTheme: ListTileThemeData(
      iconColor: Ui.muted,
      textColor: Ui.text,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14),
      minLeadingWidth: 28,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: Ui.cardDeep,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: Ui.line),
      ),
      textStyle: TextStyle(color: Ui.text, fontSize: 12),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: Ui.panel,
      surfaceTintColor: Colors.transparent,
      textStyle: TextStyle(color: Ui.text, fontSize: 14, fontWeight: FontWeight.w600),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: Ui.line),
      ),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: Ui.red,
      linearTrackColor: Ui.line,
      circularTrackColor: Ui.line,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: Ui.panel,
      height: 68,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      indicatorColor: Ui.red.withValues(alpha: .16),
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        final on = states.contains(WidgetState.selected);
        return TextStyle(
          fontSize: 11,
          fontWeight: on ? FontWeight.w800 : FontWeight.w600,
          color: on ? Ui.red : Ui.navOff,
        );
      }),
      iconTheme: WidgetStateProperty.resolveWith((states) {
        final on = states.contains(WidgetState.selected);
        return IconThemeData(color: on ? Ui.red : Ui.navOff, size: on ? 24 : 22);
      }),
    ),
    bottomNavigationBarTheme: BottomNavigationBarThemeData(
      backgroundColor: Ui.panel,
      selectedItemColor: Ui.red,
      unselectedItemColor: Ui.navOff,
      selectedLabelStyle: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800),
      unselectedLabelStyle: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
      type: BottomNavigationBarType.fixed,
      elevation: 0,
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: Ui.card,
      contentTextStyle: TextStyle(color: Ui.text, fontWeight: FontWeight.w600),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(13),
        side: BorderSide(color: Ui.line),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: Ui.panel,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: Ui.line),
      ),
      titleTextStyle: TextStyle(color: Ui.text, fontSize: 19, fontWeight: FontWeight.w800),
      contentTextStyle: TextStyle(color: Ui.muted, height: 1.45),
    ),
    drawerTheme: DrawerThemeData(
      backgroundColor: Ui.cardDeep,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.horizontal(right: Radius.circular(22)),
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: Ui.panel,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      dragHandleColor: Ui.dim,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((states) =>
          states.contains(WidgetState.selected) ? Ui.palette.onAccent : Ui.muted),
      trackColor: WidgetStateProperty.resolveWith((states) =>
          states.contains(WidgetState.selected) ? Ui.red : Ui.line),
    ),
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith((states) =>
          states.contains(WidgetState.selected) ? Ui.red : Colors.transparent),
      checkColor: WidgetStatePropertyAll(Ui.palette.onAccent),
      side: BorderSide(color: Ui.muted),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
    ),
    radioTheme: RadioThemeData(
      fillColor: WidgetStateProperty.resolveWith((states) =>
          states.contains(WidgetState.selected) ? Ui.red : Ui.muted),
    ),
  );
}
