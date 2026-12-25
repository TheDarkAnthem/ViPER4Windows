import 'package:fluent_ui/fluent_ui.dart';
import 'package:viper4windows/theme/app_colors.dart';

/// The current output device, shown in the title bar.
class DeviceChip extends StatelessWidget {
  const DeviceChip({required this.name, super.key});

  final String name;

  @override
  Widget build(BuildContext context) {
    const live = Color(0xFF00E676);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: live,
            boxShadow: [
              BoxShadow(
                color: live.withValues(alpha: 0.5),
                blurRadius: 4,
                spreadRadius: 1,
              ),
            ],
          ),
        ),
        const SizedBox(width: 7),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 320),
          child: Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 11.5, color: AppColors.railText),
          ),
        ),
      ],
    );
  }
}
