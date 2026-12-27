import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import '../../authentication/matric.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/config/cloudinary_config.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/utils/text_format.dart';
import '../../../core/widgets/nx_snackbar.dart';

class EditProfileScreen extends StatefulWidget {
  final String currentName;
  final String? currentAvatarUrl;

  const EditProfileScreen({
    super.key,
    required this.currentName,
    this.currentAvatarUrl,
  });

  @override
  State<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends State<EditProfileScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _imagePicker = ImagePicker();
  final _supabase = Supabase.instance.client;

  Uint8List? _selectedImageBytes;
  String? _selectedImageName;
  bool _isSaving = false;
  bool _isUploadingImage = false;
  String? _avatarUrl;

  @override
  void initState() {
    super.initState();
    _nameController.text = widget.currentName;
    _avatarUrl = widget.currentAvatarUrl;
    _loadMatric();
  }

  // Read-only: Matric No. and Email are corrected by NexRide Admin only.
  String _matric = '';

  Future<void> _loadMatric() async {
    final user = _supabase.auth.currentUser;
    if (user == null) return;
    try {
      final row = await _supabase
          .from('profiles')
          .select('matric_no')
          .eq('id', user.id)
          .maybeSingle();
      final m = row?['matric_no']?.toString().trim() ?? '';
      if (mounted) {
        setState(() => _matric = m.isNotEmpty ? m.toUpperCase() : matricFromUpsiEmail(user.email));
      }
    } catch (e) {
      debugPrint('Load Matric No.: $e');
    }
  }

  Widget _readOnly(String label, String value, IconData icon) => Padding(
        padding: const EdgeInsets.only(top: 14),
        child: TextFormField(
          key: ValueKey('$label:$value'),
          initialValue: value.isEmpty ? '-' : value,
          readOnly: true,
          enabled: false,
          decoration: InputDecoration(
            labelText: label,
            helperText: 'Ask NexRide Admin to change this.',
            prefixIcon: Icon(icon, color: const Color(0xFF6A2C91)),
            suffixIcon: const Icon(Icons.lock_outline_rounded, size: 18),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
      );

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _pickImage() async {
    if (_isSaving || _isUploadingImage) return;

    try {
      final XFile? image = await _imagePicker.pickImage(
        source: ImageSource.gallery,
        imageQuality: 85,
        maxWidth: 1024,
        maxHeight: 1024,
      );

      if (image == null || !mounted) return;

      final bytes = await image.readAsBytes();

      if (!mounted) return;

      setState(() {
        _selectedImageBytes = bytes;
        _selectedImageName = image.name;
      });
    } catch (e) {
      debugPrint('Image selection error: $e');

      if (!mounted) return;

      showAppSnack(
        context,
        'Unable to select the photo. Please try again.',
        success: false,
      );
    }
  }

  Future<String> _uploadImage(
    Uint8List imageBytes, {
    required String fileName,
  }) async {
    final uri = Uri.parse(
      'https://api.cloudinary.com/v1_1/'
      '${CloudinaryConfig.cloudName}/image/upload',
    );

    final request = http.MultipartRequest('POST', uri)
      ..fields['upload_preset'] = CloudinaryConfig.uploadPreset
      ..fields['folder'] = 'nexride/profiles'
      ..files.add(
        http.MultipartFile.fromBytes(
          'file',
          imageBytes,
          filename: fileName.isEmpty ? 'profile_photo.jpg' : fileName,
        ),
      );

    final streamedResponse = await request.send();
    final response = await http.Response.fromStream(streamedResponse);

    if (response.statusCode < 200 || response.statusCode >= 300) {
      debugPrint(
        'Cloudinary upload error '
        '(${response.statusCode}): ${response.body}',
      );

      throw Exception('Photo upload failed: ${response.statusCode}');
    }

    final responseData = jsonDecode(response.body) as Map<String, dynamic>;

    final secureUrl = responseData['secure_url'] as String?;

    if (secureUrl == null || secureUrl.isEmpty) {
      throw Exception('Cloudinary did not return an image URL.');
    }

    return secureUrl;
  }

  Future<void> _saveProfile() async {
    if (!_formKey.currentState!.validate()) return;

    final user = _supabase.auth.currentUser;

    if (user == null) {
      showAppSnack(context, 'Please log in again.', success: false);
      return;
    }

    setState(() {
      _isSaving = true;
      _isUploadingImage = _selectedImageBytes != null;
    });

    try {
      String? newAvatarUrl = _avatarUrl;

      if (_selectedImageBytes != null) {
        newAvatarUrl = await _uploadImage(
          _selectedImageBytes!,
          fileName: _selectedImageName ?? 'profile_photo.jpg',
        );

        if (!mounted) return;

        setState(() {
          _isUploadingImage = false;
        });
      }

      final updatedName = nxTitleCase(_nameController.text);

      await _supabase.from('profiles').upsert({
        'id': user.id,
        'full_name': updatedName,
        'avatar_url': newAvatarUrl,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      });

      if (!mounted) return;

      Navigator.of(
        context,
      ).pop({'full_name': updatedName, 'avatar_url': newAvatarUrl});
    } catch (e) {
      if (!mounted) return;

      showAppSnack(
        context,
        _isUploadingImage
            ? 'Upload failed. Please try again.'
            : 'Unable to save profile. Please try again.',
        success: false,
      );

      debugPrint('Profile save error: $e');
    } finally {
      if (mounted) {
        setState(() {
          _isSaving = false;
          _isUploadingImage = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    ImageProvider? avatarImage;

    if (_selectedImageBytes != null) {
      avatarImage = MemoryImage(_selectedImageBytes!);
    } else if (_avatarUrl != null && _avatarUrl!.isNotEmpty) {
      avatarImage = NetworkImage(_avatarUrl!);
    }

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('Edit Profile'),
        backgroundColor: AppColors.background,
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Column(
                    children: [
                      CircleAvatar(
                        radius: 52,
                        backgroundColor: AppColors.primaryLight,
                        backgroundImage: avatarImage,
                        child: avatarImage == null
                            ? const Icon(
                                Icons.person_rounded,
                                size: 52,
                                color: Color(0xFF6A2C91),
                              )
                            : null,
                      ),
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        onPressed: _isSaving ? null : _pickImage,
                        icon: const Icon(
                          Icons.image_outlined,
                          color: Color(0xFF6A2C91),
                        ),
                        label: const Text('Choose Profile Photo'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFF6A2C91),
                          side: const BorderSide(color: Color(0xFF6A2C91)),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                      ),
                      if (_selectedImageBytes != null)
                        const Padding(
                          padding: EdgeInsets.only(top: 4),
                          child: Text(
                            'New photo selected',
                            style: TextStyle(
                              color: Color(0xFF6A2C91),
                              fontSize: 12,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),

                const SizedBox(height: 32),

                Text('Personal Information', style: AppTextStyles.heading),
                const SizedBox(height: 8),
                Text(
                  'Update the name and photo displayed on your NexRide profile.',
                  style: AppTextStyles.secondary,
                ),
                const SizedBox(height: 28),

                TextFormField(
                  controller: _nameController,
                  textCapitalization: TextCapitalization.words,
                  maxLength: 100,
                  decoration: InputDecoration(
                    labelText: 'Full Name',
                    hintText: 'Enter your full name',
                    prefixIcon: const Icon(
                      Icons.person_outline_rounded,
                      color: Color(0xFF6A2C91),
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(
                        color: Color(0xFF6A2C91),
                        width: 1.5,
                      ),
                    ),
                  ),
                  validator: (value) {
                    if (value == null || value.trim().isEmpty) {
                      return 'Please enter your full name.';
                    }

                    if (value.trim().length < 2) {
                      return 'Name must contain at least 2 characters.';
                    }

                    return null;
                  },
                ),
                _readOnly('Matric No.', _matric, Icons.badge_outlined),
                _readOnly(
                  'Email',
                  _supabase.auth.currentUser?.email ?? '',
                  Icons.mail_outline_rounded,
                ),

                const SizedBox(height: 24),

                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: _isSaving ? null : _saveProfile,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF6A2C91),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: _isSaving
                        ? Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Text(
                                _isUploadingImage
                                    ? 'Uploading photo...'
                                    : 'Saving...',
                              ),
                            ],
                          )
                        : const Text('Save Changes'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
