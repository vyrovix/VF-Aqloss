import 'package:aqloss/services/linux_file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('aqloss/file_picker');
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return '/tmp/selected';
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('file open uses the shared native picker channel', () async {
    final result = await LinuxFilePicker.pickFile(
      title: 'Install plugin',
      extensions: const ['aqx'],
      initialDirectory: '/tmp/plugins',
    );

    expect(result, '/tmp/selected');
    expect(calls, hasLength(1));
    expect(calls.single.method, 'pickFile');
    expect(calls.single.arguments, {
      'title': 'Install plugin',
      'extensions': ['aqx'],
      'initialDirectory': '/tmp/plugins',
    });
  });

  test('file save uses the shared native picker channel', () async {
    final result = await LinuxFilePicker.saveFile(
      title: 'Export backup',
      fileName: 'backup.json',
      extensions: const ['json'],
    );

    expect(result, '/tmp/selected');
    expect(calls, hasLength(1));
    expect(calls.single.method, 'saveFile');
    expect(calls.single.arguments, {
      'title': 'Export backup',
      'fileName': 'backup.json',
      'extensions': ['json'],
    });
  });

  test('folder selection uses the shared native picker channel', () async {
    final result = await LinuxFilePicker.pickDirectory(
      title: 'Select music folder',
      initialDirectory: '/home/user/Music',
    );

    expect(result, '/tmp/selected');
    expect(calls, hasLength(1));
    expect(calls.single.method, 'pickDirectory');
    expect(calls.single.arguments, {
      'title': 'Select music folder',
      'extensions': <String>[],
      'initialDirectory': '/home/user/Music',
    });
  });

  test('omits optional native arguments when they are not provided', () async {
    await LinuxFilePicker.pickFile();

    expect(calls.single.arguments, {
      'title': 'Open file',
      'extensions': <String>[],
    });
  });
}
