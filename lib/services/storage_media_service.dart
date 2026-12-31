import 'dart:convert';
import 'dart:typed_data';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:http/http.dart' as http;

/// A denied track must stay invisible to viewers outside its audience.
class MapTrackAccessDenied implements Exception {
  const MapTrackAccessDenied();
}

/// Private media requests carry a fresh Auth token. The server checks current
/// canonical membership on each operation and never returns a download token.
class StorageMediaService {
  Uri get endpoint {
    final project = Firebase.app().options.projectId;
    const emulatorOrigin = String.fromEnvironment('FIREBASE_FUNCTIONS_EMULATOR_ORIGIN');
    if (project.startsWith('demo-') && emulatorOrigin.isNotEmpty) {
      return Uri.parse('$emulatorOrigin/$project/europe-west1/storageMedia');
    }
    return Uri.https('europe-west1-$project.cloudfunctions.net', '/storageMedia');
  }

  String publicUrl(String id) => endpoint.replace(queryParameters: {'id': id}).toString();

  Future<http.Response> _request(String method, Map<String, String> query,
      {Object? json, Uint8List? bytes, String? range}) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw StateError('Sign in to access media.');
    final token = await user.getIdToken();
    if (FirebaseAuth.instance.currentUser?.uid != user.uid) {
      throw StateError('Your session changed.');
    }
    final request = http.Request(method, endpoint.replace(queryParameters:query));
    request.headers['Authorization'] = 'Bearer $token';
    if (range != null) request.headers['Range'] = range;
    if (bytes != null) {
      request.headers['Content-Type'] = 'application/octet-stream';
      request.bodyBytes = bytes;
    } else if (json != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(json);
    }
    final client = http.Client();
    try {
      final result = await http.Response.fromStream(await client.send(request));
      if (FirebaseAuth.instance.currentUser?.uid != user.uid) {
        throw StateError('Your session changed.');
      }
      if (result.statusCode == 403 && query.containsKey('targetId')) {
        throw const MapTrackAccessDenied();
      }
      if (result.statusCode != 200 && result.statusCode != 206) {
        throw StateError('Media operation unavailable for your current access.');
      }
      return result;
    } finally {
      client.close();
    }
  }

  Future<String> upload({required String kind, required Uint8List bytes,
      required String fileName, required String contentType, String? bandId,
      String? trackTitle, String? trackInfo}) async {
    final started = jsonDecode((await _request('POST', {'action':'begin'}, json:{
      'kind':kind, 'bandId':bandId, 'fileName':fileName,
      if (trackTitle != null) 'trackTitle':trackTitle,
      if (trackInfo != null) 'trackInfo':trackInfo,
      'contentType':contentType, 'byteLength':bytes.length,
    })).body) as Map<String, dynamic>;
    final id = started['id'] as String;
    final chunkBytes = started['chunkBytes'] as int;
    for (var offset = 0; offset < bytes.length; offset += chunkBytes) {
      final end = offset + chunkBytes < bytes.length ? offset + chunkBytes : bytes.length;
      await _request('PUT', {'action':'part','id':id,'index':'${offset ~/ chunkBytes}'},
        bytes:Uint8List.sublistView(bytes, offset, end));
    }
    await _request('POST', {'action':'finish','id':id});
    return id;
  }

  Future<void> registerBandFile(String id, String category, String bandId) async {
    await _request('POST', {'action':'register-band-file','id':id},
      json:{'category':category,'bandId':bandId});
  }

  Future<bool> supportsMapTracks() async {
    final result = await _request('GET', {'action': 'capabilities'})
        .timeout(const Duration(seconds: 6));
    final features = jsonDecode(result.body);
    return features is Map && features['mapTrack'] == true;
  }

  Future<Map<String, dynamic>> trackMetadata(String id, String source, String targetId) async {
    final response = await _request('GET', {
      'action': 'metadata', 'id': id, 'source': source, 'targetId': targetId,
      'includeReviewStatus': 'true',
    }).timeout(const Duration(seconds: 15));
    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  Future<Uint8List> download(String id, {bool moderationReview = false,
      String? source, String? targetId}) async {
    final query = {'id': id, if (moderationReview) 'review': 'true',
      if (source != null) 'source': source, if (targetId != null) 'targetId': targetId};
    return _download(query);
  }

  Future<Uint8List> reportedAudio(String id, String reportId) =>
      _download({'id': id, 'review': 'true', 'reportId': reportId});

  Future<Uint8List> _download(Map<String, String> query) async {
    final metadata = jsonDecode((await _request('GET', {...query, 'action':'metadata'})).body) as Map<String,dynamic>;
    final length = metadata['byteLength'] as int;
    final output = BytesBuilder(copy: false);
    const chunkBytes = 4 * 1024 * 1024;
    for (var offset = 0; offset < length; offset += chunkBytes) {
      final end = offset + chunkBytes < length ? offset + chunkBytes - 1 : length - 1;
      final result = await _request('GET', query, range:'bytes=$offset-$end');
      if (result.bodyBytes.length != end - offset + 1) throw StateError('Incomplete media download.');
      output.add(result.bodyBytes);
    }
    return output.takeBytes();
  }

  Future<void> delete(String id, {String? bandId}) async {
    await _request('DELETE', {'id':id, if (bandId != null) 'bandId':bandId});
  }

}
