import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../config/cloudinary_config.dart';

/// Uploads a profile photo to Cloudinary (same preset and folder as
/// Edit profile) and returns its https URL.
Future<String> uploadProfilePhoto(
  Uint8List bytes, {
  String fileName = 'profile_photo.jpg',
}) async {
  final uri = Uri.parse(
    'https://api.cloudinary.com/v1_1/${CloudinaryConfig.cloudName}/image/upload',
  );
  final request = http.MultipartRequest('POST', uri)
    ..fields['upload_preset'] = CloudinaryConfig.uploadPreset
    ..fields['folder'] = 'nexride/profiles'
    ..files.add(
      http.MultipartFile.fromBytes('file', bytes, filename: fileName),
    );
  final response = await http.Response.fromStream(await request.send());
  if (response.statusCode < 200 || response.statusCode >= 300) {
    debugPrint(
      'Cloudinary upload error (${response.statusCode}): ${response.body}',
    );
    throw Exception('Photo upload failed: ${response.statusCode}');
  }
  final url = (jsonDecode(response.body) as Map)['secure_url']?.toString();
  if (url == null || url.isEmpty) {
    throw Exception('Cloudinary did not return an image URL.');
  }
  return url;
}
