// 由 tenon-design 的 tokens/*.json 生成，请勿手改。
// dart format off
import 'package:flutter/painting.dart';

abstract final class LightTokens {
  static const accentDefault = Color(0xff116ab6);
  static const accentLink = Color(0xff116ab6);
  static const accentVivid = Color(0xff229aef);
  static const accentText = Color(0xffffffff);
  static const accentFocus = Color(0xff116ab6);
  static const surfaceSelected = Color(0xffe2f0fc);
  static const surfaceMine = Color(0xffc1ddf6);
  static const surfaceApp = Color(0xfff1f1f3);
  static const surfaceSidebar = Color(0xffffffff);
  static const surfaceSunken = Color(0xfff6f6f8);
  static const surfaceRaised = Color(0xffffffff);
  static const surfaceField = Color(0xfff0f1f3);
  static const surfaceCode = Color(0xfff4f5f7);
  static const surfaceGlass = Color(0xd9ffffff);
  static const surfaceHover = Color(0x0a000000);
  static const surfacePopover = Color(0xffffffff);
  static const surfaceTooltip = Color(0xff26292e);
  static const surfaceOverlay = Color(0x66000000);
  static const wallBase = Color(0xffe7eef5);
  static const wallTopLeft = Color(0xfff5f7fa);
  static const wallTopRight = Color(0xffd2e4f3);
  static const wallBottomRight = Color(0xffe8e4f3);
  static const avatarBlueTint = Color(0xffe1effb);
  static const avatarIndigoTint = Color(0xffe6e8fb);
  static const avatarPinkTint = Color(0xfffbe6ef);
  static const avatarVioletTint = Color(0xffeee7fb);
  static const avatarTealTint = Color(0xffdaf1f2);
  static const avatarGreenTint = Color(0xffe0f2e4);
  static const avatarOliveTint = Color(0xffeff0d8);
  static const avatarSlateTint = Color(0xffe8ebef);
  static const textPrimary = Color(0xff111214);
  static const textBody = Color(0xff1f2124);
  static const textSecondary = Color(0xff565c63);
  static const textTertiary = Color(0xff666b72);
  static const textDisabled = Color(0xffb3b7bd);
  static const textTooltip = Color(0xfff1f2f3);
  static const borderSubtle = Color(0x12000000);
  static const borderDefault = Color(0x12000000);
  static const borderStrong = Color(0x26000000);
  static const statusWaiting = Color(0xffad4b00);
  static const statusWaitingDot = Color(0xfff0862a);
  static const statusCaution = Color(0xff8c6500);
  static const statusRunning = Color(0xff2a8df0);
  static const statusBackground = Color(0xff8069dc);
  static const statusError = Color(0xffbd2f28);
  static const statusErrorSolid = Color(0xffbd2f28);
  static const statusErrorSurface = Color(0xfffce1df);
  static const statusSuccess = Color(0xff1b7a36);
  static const statusSuccessSurface = Color(0xffdcf3e1);
  static const statusWaitingSurface = Color(0xfffdeedd);
  static const statusInterrupted = Color(0xff666b72);
  static const statusStarting = Color(0xffb3b7bd);
  static const statusUnread = Color(0xff2a8df0);
  static const shadow1 = BoxShadow(offset: Offset(0.0, 1.0), blurRadius: 2.0, color: Color(0x1a102030));
  static const shadow2 = BoxShadow(offset: Offset(0.0, 2.0), blurRadius: 14.0, color: Color(0x1f102030));
  static const shadowMine = BoxShadow(offset: Offset(0.0, 2.0), blurRadius: 7.0, color: Color(0x26111214));
}

abstract final class DarkTokens {
  static const accentDefault = Color(0xff1f75d0);
  static const accentLink = Color(0xff8ec8ff);
  static const accentVivid = Color(0xff229aef);
  static const accentText = Color(0xffffffff);
  static const accentFocus = Color(0xff8ec8ff);
  static const surfaceSelected = Color(0xff213c57);
  static const surfaceMine = Color(0xff214f78);
  static const surfaceApp = Color(0xff131517);
  static const surfaceSidebar = Color(0xff1a1c1e);
  static const surfaceSunken = Color(0xff16181b);
  static const surfaceRaised = Color(0xff202326);
  static const surfaceField = Color(0xff2a2d31);
  static const surfaceCode = Color(0xff15171a);
  static const surfaceGlass = Color(0xd924272a);
  static const surfaceHover = Color(0x0dffffff);
  static const surfacePopover = Color(0xff202326);
  static const surfaceTooltip = Color(0xff363a3f);
  static const surfaceOverlay = Color(0x80000000);
  static const wallBase = Color(0xff111417);
  static const wallTopLeft = Color(0xff15191d);
  static const wallTopRight = Color(0xff15242f);
  static const wallBottomRight = Color(0xff1a1824);
  static const avatarBlueTint = Color(0xff1d3a55);
  static const avatarIndigoTint = Color(0xff2b2f5c);
  static const avatarPinkTint = Color(0xff4c2436);
  static const avatarVioletTint = Color(0xff3a2a59);
  static const avatarTealTint = Color(0xff173f45);
  static const avatarGreenTint = Color(0xff1e3f29);
  static const avatarOliveTint = Color(0xff3b3c19);
  static const avatarSlateTint = Color(0xff333b44);
  static const textPrimary = Color(0xfff1f2f3);
  static const textBody = Color(0xffe3e5e7);
  static const textSecondary = Color(0xffa7adb3);
  static const textTertiary = Color(0xff92999f);
  static const textDisabled = Color(0xff5d636a);
  static const textTooltip = Color(0xfff1f2f3);
  static const borderSubtle = Color(0x14ffffff);
  static const borderDefault = Color(0x14ffffff);
  static const borderStrong = Color(0x26ffffff);
  static const statusWaiting = Color(0xffffa04d);
  static const statusWaitingDot = Color(0xffff9438);
  static const statusCaution = Color(0xffe5b83b);
  static const statusRunning = Color(0xff4ba3fb);
  static const statusBackground = Color(0xffa897f5);
  static const statusError = Color(0xffff7b72);
  static const statusErrorSolid = Color(0xffcf3f38);
  static const statusErrorSurface = Color(0xff43211f);
  static const statusSuccess = Color(0xff5fcb7d);
  static const statusSuccessSurface = Color(0xff183524);
  static const statusWaitingSurface = Color(0xff3b2a18);
  static const statusInterrupted = Color(0xff92999f);
  static const statusStarting = Color(0xff5d636a);
  static const statusUnread = Color(0xff4ba3fb);
  static const shadow1 = BoxShadow(offset: Offset(0.0, 1.0), blurRadius: 2.0, color: Color(0x55000000));
  static const shadow2 = BoxShadow(offset: Offset(0.0, 2.0), blurRadius: 14.0, color: Color(0x77000000));
  static const shadowMine = BoxShadow(offset: Offset(0.0, 0.0), blurRadius: 0.0, color: Color(0x00000000));
}

/// 深蓝底调，名字和 [DarkTokens] 相同。
abstract final class NavyTokens {
  static const accentDefault = Color(0xff1f75d0);
  static const accentLink = Color(0xff8ec8ff);
  static const accentVivid = Color(0xff229aef);
  static const accentText = Color(0xffffffff);
  static const accentFocus = Color(0xff8ec8ff);
  static const surfaceSelected = Color(0xff213c57);
  static const surfaceMine = Color(0xff214f78);
  static const surfaceApp = Color(0xff151e26);
  static const surfaceSidebar = Color(0xff1c2733);
  static const surfaceSunken = Color(0xff18222c);
  static const surfaceRaised = Color(0xff1f2b37);
  static const surfaceField = Color(0xff2a3846);
  static const surfaceCode = Color(0xff16202a);
  static const surfaceGlass = Color(0xd9223040);
  static const surfaceHover = Color(0x0dffffff);
  static const surfacePopover = Color(0xff1f2b37);
  static const surfaceTooltip = Color(0xff33434f);
  static const surfaceOverlay = Color(0x80000000);
  static const wallBase = Color(0xff131c25);
  static const wallTopLeft = Color(0xff17212b);
  static const wallTopRight = Color(0xff17303f);
  static const wallBottomRight = Color(0xff1c2036);
  static const avatarBlueTint = Color(0xff1d3a55);
  static const avatarIndigoTint = Color(0xff2b2f5c);
  static const avatarPinkTint = Color(0xff4c2436);
  static const avatarVioletTint = Color(0xff3a2a59);
  static const avatarTealTint = Color(0xff173f45);
  static const avatarGreenTint = Color(0xff1e3f29);
  static const avatarOliveTint = Color(0xff3b3c19);
  static const avatarSlateTint = Color(0xff333b44);
  static const textPrimary = Color(0xfff3f6f9);
  static const textBody = Color(0xffe0e6eb);
  static const textSecondary = Color(0xffa9b6c2);
  static const textTertiary = Color(0xff93a4b4);
  static const textDisabled = Color(0xff5d6d7b);
  static const textTooltip = Color(0xfff1f2f3);
  static const borderSubtle = Color(0x12ffffff);
  static const borderDefault = Color(0x12ffffff);
  static const borderStrong = Color(0x24ffffff);
  static const statusWaiting = Color(0xffffa95e);
  static const statusWaitingDot = Color(0xffff9438);
  static const statusCaution = Color(0xffe8be4a);
  static const statusRunning = Color(0xff55aefb);
  static const statusBackground = Color(0xffa897f5);
  static const statusError = Color(0xffff8a82);
  static const statusErrorSolid = Color(0xffcf3f38);
  static const statusErrorSurface = Color(0xff47272c);
  static const statusSuccess = Color(0xff68d186);
  static const statusSuccessSurface = Color(0xff18392f);
  static const statusWaitingSurface = Color(0xff3f3426);
  static const statusInterrupted = Color(0xff93a4b4);
  static const statusStarting = Color(0xff5d6d7b);
  static const statusUnread = Color(0xff55aefb);
  static const shadow1 = BoxShadow(offset: Offset(0.0, 1.0), blurRadius: 2.0, color: Color(0x55000000));
  static const shadow2 = BoxShadow(offset: Offset(0.0, 2.0), blurRadius: 14.0, color: Color(0x77000000));
  static const shadowMine = BoxShadow(offset: Offset(0.0, 0.0), blurRadius: 0.0, color: Color(0x00000000));
}

abstract final class RadiusTokens {
  static const radiusSm = 6.0;
  static const radiusMd = 10.0;
  static const radiusLg = 16.0;
  static const radiusXl = 22.0;
  static const radiusFull = 999.0;
}

abstract final class SpaceTokens {
  static const space4 = 4.0;
  static const space8 = 8.0;
  static const space12 = 12.0;
  static const space16 = 16.0;
  static const space24 = 24.0;
  static const space32 = 32.0;
}

abstract final class ToolTokens {
  static const read = Color(0xff3c9ce8);
  static const search = Color(0xff8774e1);
  static const edit = Color(0xfff0922b);
  static const exec = Color(0xff5f6b7a);
  static const think = Color(0xff9a9fa7);
  static const fail = Color(0xffe5534b);
}

/// 头像的渐变，从上到下。放表情时的淡底随深浅变，在各套颜色的 avatar*Tint。
const avatarGradients = <String, List<Color>>{
  'blue': [Color(0xff52a4e3), Color(0xff2c7cc8)],
  'indigo': [Color(0xff8d98ee), Color(0xff5865ce)],
  'pink': [Color(0xffe57ea3), Color(0xffc94b7d)],
  'violet': [Color(0xffaa94eb), Color(0xff7c5ccd)],
  'teal': [Color(0xff4aaab9), Color(0xff28869a)],
  'green': [Color(0xff55ae75), Color(0xff318b54)],
  'olive': [Color(0xffa3a34a), Color(0xff7a7a27)],
  'slate': [Color(0xff94a1ae), Color(0xff616e7c)],
};

/// 一种文字角色。sizes 依次是小、标准、大。
final class TypeToken {
  const TypeToken(this.sizes, this.weight, this.height);
  final List<double> sizes;
  final int weight;
  final double height;
}

abstract final class TypeTokens {
  static const page = TypeToken([28.0, 30.0, 34.0], 700, 1.25);
  static const title = TypeToken([16.0, 17.0, 19.0], 600, 1.35);
  static const body = TypeToken([15.0, 16.0, 18.0], 400, 1.65);
  static const ui = TypeToken([15.0, 16.0, 18.0], 400, 1.4);
  static const meta = TypeToken([12.0, 13.0, 15.0], 400, 1.4);
  static const code = TypeToken([12.0, 13.0, 15.0], 400, 1.65);
  static const micro = TypeToken([10.0, 11.0, 12.0], 600, 1.3);
}

/// 手机的尺寸，依次是小、标准、大。
abstract final class SizeTokens {
  static const row = <double>[42.0, 44.0, 50.0];
  static const rowTall = <double>[60.0, 64.0, 72.0];
  static const rowMedium = <double>[54.0, 58.0, 64.0];
  static const avatar = <double>[44.0, 46.0, 52.0];
  static const avatarMedium = <double>[38.0, 40.0, 44.0];
  static const icon = <double>[18.0, 18.0, 20.0];
  static const iconToolbar = <double>[20.0, 20.0, 22.0];
  static const iconNav = <double>[22.0, 22.0, 24.0];
  static const indent = <double>[28.0, 28.0, 31.0];
  static const button = <double>[42.0, 44.0, 48.0];
  static const stepRow = <double>[28.0, 30.0, 34.0];
}

/// 一套内置主题在一种底色下的颜色。
final class ThemeColors {
  const ThemeColors({required this.accentDefault, required this.accentLink, required this.accentVivid, required this.surfaceSelected, required this.surfaceMine, required this.wallBase, required this.wallTopLeft, required this.wallTopRight, required this.wallBottomRight});
  final Color accentDefault;
  final Color accentLink;
  final Color accentVivid;
  final Color surfaceSelected;
  final Color surfaceMine;
  final Color wallBase;
  final Color wallTopLeft;
  final Color wallTopRight;
  final Color wallBottomRight;
}

/// 内置主题，sky 是默认。
const builtinThemes = <String, ({ThemeColors light, ThemeColors dark, ThemeColors navy})>{
  'sky': (light: ThemeColors(accentDefault: Color(0xff116ab6), accentLink: Color(0xff116ab6), accentVivid: Color(0xff229aef), surfaceSelected: Color(0xffe2f0fc), surfaceMine: Color(0xffc1ddf6), wallBase: Color(0xffe7eef5), wallTopLeft: Color(0xfff5f7fa), wallTopRight: Color(0xffd2e4f3), wallBottomRight: Color(0xffe8e4f3)), dark: ThemeColors(accentDefault: Color(0xff1f75d0), accentLink: Color(0xff8ec8ff), accentVivid: Color(0xff229aef), surfaceSelected: Color(0xff213c57), surfaceMine: Color(0xff214f78), wallBase: Color(0xff111417), wallTopLeft: Color(0xff15191d), wallTopRight: Color(0xff15242f), wallBottomRight: Color(0xff1a1824)), navy: ThemeColors(accentDefault: Color(0xff1f75d0), accentLink: Color(0xff8ec8ff), accentVivid: Color(0xff229aef), surfaceSelected: Color(0xff213c57), surfaceMine: Color(0xff214f78), wallBase: Color(0xff131c25), wallTopLeft: Color(0xff17212b), wallTopRight: Color(0xff17303f), wallBottomRight: Color(0xff1c2036))),
  'mint': (light: ThemeColors(accentDefault: Color(0xff137a56), accentLink: Color(0xff137a56), accentVivid: Color(0xff1fa876), surfaceSelected: Color(0xffdcf3e9), surfaceMine: Color(0xffc0e4d3), wallBase: Color(0xffe8f1ec), wallTopLeft: Color(0xfff6f8ee), wallTopRight: Color(0xffcfe7dc), wallBottomRight: Color(0xffe2eed4)), dark: ThemeColors(accentDefault: Color(0xff1a7d5a), accentLink: Color(0xff62d0a2), accentVivid: Color(0xff1fa876), surfaceSelected: Color(0xff1c4134), surfaceMine: Color(0xff1f5442), wallBase: Color(0xff101513), wallTopLeft: Color(0xff161a15), wallTopRight: Color(0xff13271f), wallBottomRight: Color(0xff1a2016)), navy: ThemeColors(accentDefault: Color(0xff1a7d5a), accentLink: Color(0xff62d0a2), accentVivid: Color(0xff1fa876), surfaceSelected: Color(0xff1c4134), surfaceMine: Color(0xff1f5442), wallBase: Color(0xff121d1f), wallTopLeft: Color(0xff17231f), wallTopRight: Color(0xff143029), wallBottomRight: Color(0xff1b2a22))),
  'amber': (light: ThemeColors(accentDefault: Color(0xff8d5c0c), accentLink: Color(0xff8d5c0c), accentVivid: Color(0xffc0820f), surfaceSelected: Color(0xfff9edd3), surfaceMine: Color(0xffeedcb4), wallBase: Color(0xfff4eee3), wallTopLeft: Color(0xfffaf6ec), wallTopRight: Color(0xfff3dfc0), wallBottomRight: Color(0xfff1dcd2)), dark: ThemeColors(accentDefault: Color(0xff8f5f12), accentLink: Color(0xffe6b65c), accentVivid: Color(0xffc0820f), surfaceSelected: Color(0xff42341a), surfaceMine: Color(0xff54411d), wallBase: Color(0xff151310), wallTopLeft: Color(0xff1a1814), wallTopRight: Color(0xff2a2114), wallBottomRight: Color(0xff261a17)), navy: ThemeColors(accentDefault: Color(0xff8f5f12), accentLink: Color(0xffe6b65c), accentVivid: Color(0xffc0820f), surfaceSelected: Color(0xff42341a), surfaceMine: Color(0xff54411d), wallBase: Color(0xff181c20), wallTopLeft: Color(0xff20201e), wallTopRight: Color(0xff2d271c), wallBottomRight: Color(0xff292024))),
  'lilac': (light: ThemeColors(accentDefault: Color(0xff6a55c4), accentLink: Color(0xff6652bc), accentVivid: Color(0xff8a73e4), surfaceSelected: Color(0xffebe7fb), surfaceMine: Color(0xffd7cff6), wallBase: Color(0xffebe8f4), wallTopLeft: Color(0xfff7f3fa), wallTopRight: Color(0xffdad5f2), wallBottomRight: Color(0xfff3dfec)), dark: ThemeColors(accentDefault: Color(0xff6f5bc9), accentLink: Color(0xffb3a4fa), accentVivid: Color(0xff8a73e4), surfaceSelected: Color(0xff332c57), surfaceMine: Color(0xff41367a), wallBase: Color(0xff131218), wallTopLeft: Color(0xff18161d), wallTopRight: Color(0xff211d33), wallBottomRight: Color(0xff271a26)), navy: ThemeColors(accentDefault: Color(0xff6f5bc9), accentLink: Color(0xffb3a4fa), accentVivid: Color(0xff8a73e4), surfaceSelected: Color(0xff332c57), surfaceMine: Color(0xff41367a), wallBase: Color(0xff151a28), wallTopLeft: Color(0xff1b1d2c), wallTopRight: Color(0xff24234a), wallBottomRight: Color(0xff2a2036))),
  'rose': (light: ThemeColors(accentDefault: Color(0xffb23767), accentLink: Color(0xffb23767), accentVivid: Color(0xffdc5589), surfaceSelected: Color(0xfffbe4ed), surfaceMine: Color(0xfff4ccda), wallBase: Color(0xfff4eaee), wallTopLeft: Color(0xfffbf4f1), wallTopRight: Color(0xfff1d5e0), wallBottomRight: Color(0xffe8dff3)), dark: ThemeColors(accentDefault: Color(0xffb23f6b), accentLink: Color(0xfff692b7), accentVivid: Color(0xffdc5589), surfaceSelected: Color(0xff4a2536), surfaceMine: Color(0xff642c45), wallBase: Color(0xff161214), wallTopLeft: Color(0xff1b1617), wallTopRight: Color(0xff2c1a22), wallBottomRight: Color(0xff1e1a28)), navy: ThemeColors(accentDefault: Color(0xffb23f6b), accentLink: Color(0xfff692b7), accentVivid: Color(0xffdc5589), surfaceSelected: Color(0xff4a2536), surfaceMine: Color(0xff642c45), wallBase: Color(0xff191a24), wallTopLeft: Color(0xff211c26), wallTopRight: Color(0xff331f30), wallBottomRight: Color(0xff22213a))),
  'plain': (light: ThemeColors(accentDefault: Color(0xff46515e), accentLink: Color(0xff46515e), accentVivid: Color(0xff66727f), surfaceSelected: Color(0xffe6e9ec), surfaceMine: Color(0xffced4da), wallBase: Color(0xffededf0), wallTopLeft: Color(0xffededf0), wallTopRight: Color(0xffededf0), wallBottomRight: Color(0xffededf0)), dark: ThemeColors(accentDefault: Color(0xff56626f), accentLink: Color(0xffb9c4ce), accentVivid: Color(0xff66727f), surfaceSelected: Color(0xff33393f), surfaceMine: Color(0xff3a434c), wallBase: Color(0xff121416), wallTopLeft: Color(0xff121416), wallTopRight: Color(0xff121416), wallBottomRight: Color(0xff121416)), navy: ThemeColors(accentDefault: Color(0xff56626f), accentLink: Color(0xffb9c4ce), accentVivid: Color(0xff66727f), surfaceSelected: Color(0xff33393f), surfaceMine: Color(0xff3a434c), wallBase: Color(0xff141c24), wallTopLeft: Color(0xff141c24), wallTopRight: Color(0xff141c24), wallBottomRight: Color(0xff141c24))),
};
