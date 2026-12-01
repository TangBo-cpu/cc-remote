import 'package:flutter/material.dart';

import 'signal_console_theme.dart';

/// Noto Emoji 的扁平彩色字形（Apache-2.0，署名见 assets/noto/README.md）。
///
/// 保留字形原色，不随选中或语义色切换图标集；禁用态降低透明度。
enum NotoGlyph {
  archive('archive', 'file-cabinet'),
  arrowLeftRight('arrowLeftRight', 'left-right-arrow'),
  arrowUpRight('arrowUpRight', 'up-right-arrow'),
  ban('ban', 'prohibited'),
  bell('bell', 'bell'),
  blocks('blocks', 'input-symbols'),
  brain('brain', 'brain'),
  calendarX('calendarX', 'calendar'),
  camera('camera', 'camera'),
  check('check', 'check-mark'),
  circleAlert('circleAlert', 'red-exclamation-mark'),
  circleCheck('circleCheck', 'check-mark-button'),
  circlePause('circlePause', 'pause-button'),
  cloudOff('cloudOff', 'cloud'),
  copy('copy', 'clipboard'),
  cpu('cpu', 'brain'),
  diamond('diamond', 'gem-stone'),
  eye('eye', 'eye'),
  feather('feather', 'feather'),
  file('file', 'page-facing-up'),
  fileText('fileText', 'page-facing-up'),
  folder('folder', 'file-folder'),
  folderOpen('folderOpen', 'open-file-folder'),
  globe('globe', 'globe-with-meridians'),
  image('image', 'framed-picture'),
  link('link', 'link'),
  lockKeyhole('lockKeyhole', 'locked'),
  monitor('monitor', 'desktop-computer'),
  monitorSmartphone('monitorSmartphone', 'desktop-computer'),
  moonStar('moonStar', 'crescent-moon'),
  packageBox('package', 'package'),
  pause('pause', 'pause-button'),
  pencil('pencil', 'pencil'),
  play('play', 'play-button'),
  plus('plus', 'plus'),
  qrCode('qrCode', 'input-numbers'),
  route('route', 'motorway'),
  search('search', 'magnifying-glass-tilted-left'),
  settings('settings', 'gear'),
  shield('shield', 'shield'),
  slidersHorizontal('slidersHorizontal', 'control-knobs'),
  smartphone('smartphone', 'mobile-phone'),
  sparkle('sparkle', 'sparkles'),
  sparkles('sparkles', 'sparkles'),
  sun('sun', 'sun'),
  sunMoon('sunMoon', 'crescent-moon'),
  trash2('trash2', 'wastebasket'),
  triangleAlert('triangleAlert', 'warning'),
  type('type', 'input-latin-uppercase'),
  uploadCloud('uploadCloud', 'outbox-tray'),
  user('user', 'bust-in-silhouette'),
  wrench('wrench', 'wrench');

  const NotoGlyph(this.assetName, this.sourceName);

  /// 资源文件名（不含扩展名），位于 assets/noto/。
  final String assetName;

  /// 上游 Noto Emoji 中的原名，供 tool/rasterize_noto_emoji.py 重新渲染。
  final String sourceName;

  String get assetPath => 'assets/noto/$assetName.png';
}

/// 渲染一个 Noto 彩色字形。尺寸走 [AppIconSizes] 阶梯。
class NotoIcon extends StatelessWidget {
  const NotoIcon(
    this.glyph, {
    super.key,
    this.size = AppIconSizes.control,
    this.semanticLabel,
    this.opacity = 1,
  });

  final NotoGlyph glyph;
  final double size;
  final String? semanticLabel;
  final double opacity;

  @override
  Widget build(BuildContext context) {
    return Image.asset(
      glyph.assetPath,
      width: size,
      height: size,
      filterQuality: FilterQuality.medium,
      semanticLabel: semanticLabel,
      excludeFromSemantics: semanticLabel == null,
      gaplessPlayback: true,
      opacity: AlwaysStoppedAnimation(opacity),
    );
  }
}

/// 功能图标沿用调用方的字形和语义色，统一由 IconTheme 处理禁用态。
class SmartIcon extends StatelessWidget {
  const SmartIcon(
    this.icon, {
    super.key,
    this.size,
    this.color,
    this.semanticLabel,
  });

  final IconData? icon;
  final double? size;
  final Color? color;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    return Icon(icon, size: size, color: color, semanticLabel: semanticLabel);
  }
}
