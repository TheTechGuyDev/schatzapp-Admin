import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/session.dart';
import '../../data/live/admin_repo.dart' show friendlyError;
import '../../theme/app_colors.dart';
import '../../widgets/file_pick.dart';
import '../../widgets/kit.dart';

/// New admins send their details (legal name, phone, address, ID card,
/// selfie and signature). They get no access to their role until a Super
/// Admin approves them.
class OnboardingPage extends StatefulWidget {
  const OnboardingPage({super.key});

  @override
  State<OnboardingPage> createState() => _OnboardingPageState();
}

class _OnboardingPageState extends State<OnboardingPage> {
  final _s = AdminSession.instance;
  SupabaseClient get _sb => Supabase.instance.client;

  late final _name = TextEditingController(text: _s.name);
  final _phone = TextEditingController();
  final _address = TextEditingController();
  (String, List<int>)? _id;
  (String, List<int>)? _selfie;
  final _sign = _SignatureController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _address.dispose();
    super.dispose();
  }

  String _mime(String name) => switch (name.split('.').last.toLowerCase()) {
        'png' => 'image/png',
        'webp' => 'image/webp',
        'pdf' => 'application/pdf',
        _ => 'image/jpeg',
      };

  Future<String> _upload(String kind, String name, List<int> bytes) async {
    final ext = name.contains('.') ? name.split('.').last.toLowerCase() : 'jpg';
    final path = '${_s.userId}/${kind}_${DateTime.now().millisecondsSinceEpoch}.$ext';
    await _sb.storage.from('admin-onboarding').uploadBinary(path, Uint8List.fromList(bytes),
        fileOptions: FileOptions(contentType: _mime(name), upsert: true));
    return path;
  }

  Future<void> _submit() async {
    final problems = [
      if (_name.text.trim().length < 3) 'legal name',
      if (_phone.text.trim().length < 7) 'phone number',
      if (_address.text.trim().length < 5) 'address',
      if (_id == null) 'ID card',
      if (_selfie == null) 'selfie',
      if (_sign.isEmpty) 'signature',
    ];
    if (problems.isNotEmpty) {
      setState(() => _error = 'Please add your ${problems.join(', ')}.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final signature = await _sign.toPng();
      if (signature == null) throw 'Please sign again.';
      final paths = await Future.wait([
        _upload('id', _id!.$1, _id!.$2),
        _upload('selfie', _selfie!.$1, _selfie!.$2),
        _upload('signature', 'signature.png', signature),
      ]);
      await _sb.rpc('admin_onboarding_submit', params: {
        'p_legal_name': _name.text.trim(),
        'p_phone': _phone.text.trim(),
        'p_address': _address.text.trim(),
        'p_id_card': paths[0],
        'p_selfie': paths[1],
        'p_signature': paths[2],
      });
      await _s.refresh();
    } catch (e) {
      if (mounted) setState(() => _error = e is String ? e : friendlyError(e));
    }
    if (mounted) setState(() => _busy = false);
  }

  Widget _fileBox(String label, String hint, (String, List<int>)? f, VoidCallback onTap, VoidCallback? onCamera) {
    return FieldBlock(
      label,
      Row(children: [
        Expanded(
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: onTap,
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: f == null ? AppColors.background : AppColors.successSoft,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppColors.border),
              ),
              child: Row(children: [
                if (f != null && !f.$1.toLowerCase().endsWith('.pdf'))
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: Image.memory(Uint8List.fromList(f.$2), width: 40, height: 40, fit: BoxFit.cover),
                  )
                else
                  Icon(f == null ? Icons.upload_file_rounded : Icons.check_circle_rounded,
                      color: f == null ? AppColors.brand : AppColors.success),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(f == null ? hint : '${f.$1} (tap to change)',
                      overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
                ),
              ]),
            ),
          ),
        ),
        if (onCamera != null) ...[
          const SizedBox(width: 8),
          IconButton.outlined(
            tooltip: 'Use the camera',
            onPressed: onCamera,
            icon: const Icon(Icons.photo_camera_outlined, color: AppColors.brand),
          ),
        ],
      ]),
    );
  }

  Widget _waiting() {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Icon(Icons.hourglass_top_rounded, color: AppColors.brand, size: 46),
      const SizedBox(height: 14),
      const Text('Waiting for approval',
          textAlign: TextAlign.center, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
      const SizedBox(height: 8),
      const Text(
        'Thanks, your details were sent. A Super Admin will check them. You can use the admin panel as soon as you are approved.',
        textAlign: TextAlign.center,
        style: TextStyle(color: AppColors.textSecondary, fontSize: 13.5, height: 1.45),
      ),
      const SizedBox(height: 22),
      FilledButton.icon(
        style: FilledButton.styleFrom(backgroundColor: AppColors.brand, minimumSize: const Size.fromHeight(44)),
        onPressed: _busy
            ? null
            : () async {
                setState(() => _busy = true);
                await _s.refresh();
                if (mounted) setState(() => _busy = false);
              },
        icon: const Icon(Icons.refresh_rounded),
        label: const Text('Check again'),
      ),
    ]);
  }

  Widget _form() {
    final rejected = _s.onboarding == 'rejected';
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Text('Complete your admin profile', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
      const SizedBox(height: 6),
      const Text(
        'Before you can use your role, send your details. A Super Admin checks and approves them.',
        style: TextStyle(color: AppColors.textSecondary, fontSize: 13.5),
      ),
      if (rejected) ...[
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: AppColors.dangerSoft, borderRadius: BorderRadius.circular(10)),
          child: Text('Your details were not approved: ${_s.onboardingNote ?? ''}\nPlease correct them and send again.',
              style: const TextStyle(color: AppColors.danger, fontSize: 12.5)),
        ),
      ],
      const SizedBox(height: 18),
      FieldBlock('Legal name (as on your ID)', TextField(controller: _name, decoration: fieldDecoration('Full legal name'))),
      FieldBlock('Phone number',
          TextField(controller: _phone, keyboardType: TextInputType.phone, decoration: fieldDecoration('+234…'))),
      FieldBlock('Home address',
          TextField(controller: _address, minLines: 2, maxLines: 3, decoration: fieldDecoration('Street, city, country'))),
      _fileBox('ID card (passport, national ID or driver\'s licence)', 'Upload a photo or PDF of your ID', _id,
          () async {
        final f = await pickFile(accept: 'image/*,.pdf');
        if (f != null) setState(() => _id = f);
      }, null),
      _fileBox('Selfie', 'Take or upload a clear photo of your face', _selfie, () async {
        final f = await pickFile(accept: 'image/*');
        if (f != null) setState(() => _selfie = f);
      }, () async {
        final f = await pickFile(accept: 'image/*', capture: 'user');
        if (f != null) setState(() => _selfie = f);
      }),
      FieldBlock(
        'Signature (sign with your mouse or finger)',
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _SignaturePad(controller: _sign),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(onPressed: () => setState(_sign.clear), child: const Text('Clear')),
          ),
        ]),
      ),
      if (_error != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Text(_error!, style: const TextStyle(color: AppColors.danger, fontSize: 12.5)),
        ),
      FilledButton(
        style: FilledButton.styleFrom(backgroundColor: AppColors.brand, minimumSize: const Size.fromHeight(46)),
        onPressed: _busy ? null : _submit,
        child: _busy
            ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
            : const Text('Send for approval'),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: AppColors.border),
                ),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  _s.onboarding == 'submitted' ? _waiting() : _form(),
                  const SizedBox(height: 10),
                  TextButton.icon(
                    onPressed: () => _s.signOut(),
                    icon: const Icon(Icons.logout_rounded, color: AppColors.danger, size: 18),
                    label: const Text('Sign out', style: TextStyle(color: AppColors.danger)),
                  ),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Collects strokes and turns them into a PNG.
class _SignatureController extends ChangeNotifier {
  final List<List<Offset>> strokes = [];
  Size size = const Size(460, 160);

  bool get isEmpty => strokes.every((s) => s.length < 2);

  void clear() {
    strokes.clear();
    notifyListeners();
  }

  void start(Offset p) {
    strokes.add([p]);
    notifyListeners();
  }

  void add(Offset p) {
    if (strokes.isEmpty) return;
    strokes.last.add(p);
    notifyListeners();
  }

  Future<List<int>?> toPng() async {
    final rec = ui.PictureRecorder();
    final canvas = Canvas(rec, Offset.zero & size);
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
    _SignaturePainter(this).paint(canvas, size);
    final img = await rec.endRecording().toImage(size.width.ceil(), size.height.ceil());
    final data = await img.toByteData(format: ui.ImageByteFormat.png);
    return data?.buffer.asUint8List();
  }
}

class _SignaturePad extends StatelessWidget {
  const _SignaturePad({required this.controller});
  final _SignatureController controller;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      controller.size = Size(c.maxWidth, 160);
      return Container(
        height: 160,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppColors.border),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: GestureDetector(
            onPanStart: (d) => controller.start(d.localPosition),
            onPanUpdate: (d) => controller.add(d.localPosition),
            child: CustomPaint(painter: _SignaturePainter(controller), size: Size.infinite),
          ),
        ),
      );
    });
  }
}

class _SignaturePainter extends CustomPainter {
  _SignaturePainter(this.c) : super(repaint: c);
  final _SignatureController c;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = const Color(0xFF111827)
      ..strokeWidth = 2.6
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    for (final s in c.strokes) {
      if (s.length < 2) continue;
      final path = Path()..moveTo(s.first.dx, s.first.dy);
      for (final pt in s.skip(1)) {
        path.lineTo(pt.dx, pt.dy);
      }
      canvas.drawPath(path, p);
    }
  }

  @override
  bool shouldRepaint(covariant _SignaturePainter old) => true;
}
