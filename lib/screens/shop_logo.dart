import 'package:fluent_ui/fluent_ui.dart';

import '../services/branding.dart';

/// Keep the supplied round mark intact without the square image corners.
class ShopLogo extends StatelessWidget {
  const ShopLogo({super.key, this.size = 72});
  final double size;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: ClipOval(
      child: ColoredBox(
        color: Colors.white,
        child: Image.asset(
          ShopBrand.logoAsset,
          fit: BoxFit.contain,
          semanticLabel: '${ShopBrand.name} logo',
        ),
      ),
    ),
  );
}
