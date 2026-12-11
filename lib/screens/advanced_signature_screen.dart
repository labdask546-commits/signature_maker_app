import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import '../widgets/custom_signature_canvas.dart';

class AdvancedSignatureScreen extends StatefulWidget {
  const AdvancedSignatureScreen({super.key});

  @override
  State<AdvancedSignatureScreen> createState() =>
      _AdvancedSignatureScreenState();
}

class _AdvancedSignatureScreenState extends State<AdvancedSignatureScreen> {
  final SignatureCanvasController _controller = SignatureCanvasController();

  // Step 1: Pen Colors & Thickness
  Color _selectedColor = Colors.black;
  double _strokeWidth = 3.5;

  // Step 3: Transparent vs Solid Background
  bool _isTransparentBg = true;

  final List<Color> _penColors = [
    Colors.black,
    Colors.blue.shade800,
    Colors.red.shade700,
    Colors.green.shade800,
    Colors.purple.shade800,
  ];

  // Step 2: Undo
  void _handleUndo() {
    setState(() {
      _controller.undo();
    });
  }

  // Step 2: Clear with Confirmation
  Future<void> _handleClear() async {
    if (_controller.isEmpty) return;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Clear Signature?'),
        content: const Text('Kya aap poora signature canvas saaf karna chahte hain?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );

    if (confirm == true) {
      setState(() {
        _controller.clear();
      });
    }
  }

  // Step 4: Save PNG locally
  Future<void> _savePng() async {
    if (_controller.isEmpty) {
      _showMessage('Pehle signature draw karein.');
      return;
    }

    final Uint8List? bytes = await _controller.exportToPng();
    if (bytes == null) {
      _showMessage('Image export nahi ho saki.');
      return;
    }

    final dir = await getApplicationDocumentsDirectory();
    final fileName = 'signature_${DateTime.now().millisecondsSinceEpoch}.png';
    final file = File('${dir.path}/$fileName');
    await file.writeAsBytes(bytes);

    _showMessage('Saved: ${file.path}');
  }

  // Step 4: Share PNG
  Future<void> _sharePng() async {
    if (_controller.isEmpty) {
      _showMessage('Pehle signature draw karein.');
      return;
    }

    final Uint8List? bytes = await _controller.exportToPng();
    if (bytes == null) return;

    final tempDir = await getTemporaryDirectory();
    final file = File(
        '${tempDir.path}/signature_${DateTime.now().millisecondsSinceEpoch}.png');
    await file.writeAsBytes(bytes);

    await Share.shareXFiles(
      [XFile(file.path)],
      text: 'My Digital Signature',
    );
  }

  void _showMessage(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Create Signature'),
        actions: [
          IconButton(
            tooltip: 'Undo',
            onPressed: _handleUndo,
            icon: const Icon(Icons.undo),
          ),
          IconButton(
            tooltip: 'Clear',
            onPressed: _handleClear,
            icon: const Icon(Icons.delete_outline),
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          children: [
            // Drawing Canvas
            Expanded(
              child: CustomSignatureCanvas(
                controller: _controller,
                penColor: _selectedColor,
                strokeWidth: _strokeWidth,
                isTransparent: _isTransparentBg,
                solidBackgroundColor: Colors.white,
              ),
            ),
            const SizedBox(height: 16),

            // Step 1: Ink Colors
            Row(
              children: [
                const Text('Ink Color: ',
                    style: TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(width: 8),
                ..._penColors.map((color) {
                  final isSelected = _selectedColor == color;
                  return GestureDetector(
                    onTap: () => setState(() => _selectedColor = color),
                    child: Container(
                      margin: const EdgeInsets.symmetric(horizontal: 6),
                      width: 30,
                      height: 30,
                      decoration: BoxDecoration(
                        color: color,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: isSelected ? Colors.amber : Colors.transparent,
                          width: 3,
                        ),
                      ),
                    ),
                  );
                }),
              ],
            ),
            const SizedBox(height: 12),

            // Step 1: Stroke Thickness Slider
            Row(
              children: [
                const Text('Thickness: ',
                    style: TextStyle(fontWeight: FontWeight.w600)),
                Expanded(
                  child: Slider(
                    min: 1.5,
                    max: 10.0,
                    value: _strokeWidth,
                    onChanged: (val) => setState(() => _strokeWidth = val),
                  ),
                ),
                Text('${_strokeWidth.toStringAsFixed(1)} px'),
              ],
            ),

            // Step 3: Transparent vs Solid Background Toggle
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Transparent Background (PNG)'),
              subtitle: Text(_isTransparentBg
                  ? 'Document par lagane ke liye best'
                  : 'Solid white background ke saath export hoga'),
              value: _isTransparentBg,
              onChanged: (val) => setState(() => _isTransparentBg = val),
            ),
            const SizedBox(height: 12),

            // Step 4: Save & Share Buttons
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _savePng,
                    icon: const Icon(Icons.save_alt),
                    label: const Text('Save PNG'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: _sharePng,
                    icon: const Icon(Icons.share),
                    label: const Text('Share PNG'),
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
