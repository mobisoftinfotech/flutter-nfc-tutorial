import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:nfc_manager/ndef_record.dart';
import 'package:nfc_manager/nfc_manager.dart';
import 'package:nfc_manager_ndef/nfc_manager_ndef.dart';
import 'package:nfc_manager/src/nfc_manager_android/pigeon.g.dart';

import 'nfc_scan_result.dart';

void main() {
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'NFC Reader/Writer',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.green),
      ),
      debugShowCheckedModeBanner: false,
      home: const HomeScreen(),
    );
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final TextEditingController _writeTextController = TextEditingController();
  String _status = '';
  bool _isScanning = false;
  final bool _isIOS = Platform.isIOS;
  bool isNfcAvailable = false;

  Future<void> _checkNfcAvailability() async {
    bool isAvailable = await NfcManager.instance.isAvailable();
    setState(() {
      isNfcAvailable = isAvailable;
    });
  }

  void startRead(BuildContext context) async {
    if (_isScanning) return;

    setState(() {
      _isScanning = true;
      _status = 'Hold a tag near the device...';
    });

    await NfcManager.instance.startSession(
      pollingOptions: {NfcPollingOption.iso14443},
      onDiscovered: (tag) async {
        try {
          final result = await _readTagData(tag);
          setState(() {
            _isScanning = false;
            _status = 'Tag read successfully!';
          });
          await NfcManager.instance.stopSession();

          // Extract NDEF text
          final ndefText = extractNdefText(result);
          if (ndefText == null || ndefText.isEmpty) {
            setState(() {
              _status = 'No valid NDEF text found.';
            });
            return;
          }
        } catch (e) {
          setState(() {
            _status = 'Error during read: $e';
            _isScanning = false;
          });
          await NfcManager.instance.stopSession();
        }
      },
    );
  }

  String? extractNdefText(NFCScanResult result) {
    final ndef = result.data['ndef'];
    if (ndef is Map && ndef['records'] is List && ndef['records'].isNotEmpty) {
      final record = ndef['records'][0];
      if (record is Map &&
          record['type'] != null &&
          record['payload'] != null) {
        if (String.fromCharCodes(record['type']) == 'T') {
          final payload = record['payload'] as List<int>;
          if (payload.isNotEmpty) {
            final langLen = payload[0];
            return String.fromCharCodes(payload.sublist(1 + langLen));
          }
        }
      }
    }
    return null;
  }

  Future<NFCScanResult> _readTagData(NfcTag tag) async {
    final result = NFCScanResult(
      tag: tag,
      timestamp: DateTime.now(),
      tagType: 'Unknown',
      uid: 'Unknown',
      data: {},
    );

    try {
      final ndef = Ndef.from(tag);
      if (ndef != null) {
        result.tagType = 'NDEF';
        if (ndef.cachedMessage != null) {
          result.data['ndef'] = {
            'records':
                ndef.cachedMessage!.records.map((record) {
                  return {'type': record.type, 'payload': record.payload};
                }).toList(),
          };
        }
      } else {
        result.tagType = 'Non-NDEF';
      }

      final TagPigeon tagData = tag.data as TagPigeon;
      if (tagData.nfcA != null) {
        final id = tagData.id;
        result.uid =
            id
                .map((b) => b.toRadixString(16).padLeft(2, '0'))
                .join()
                .toUpperCase();
        result.data['UID'] = result.uid;
      }
    } catch (e) {
      result.data['error'] = e.toString();
    }

    return result;
  }

  Future<void> _startNFCWrite() async {
    if (_writeTextController.text.trim().isEmpty) {
      setState(() {
        _status = 'Please enter text to write to the NFC card';
      });
      return;
    }

    try {
      setState(() {
        _isScanning = true;
        _status =
            _isIOS
                ? 'Hold a writable NFC card near the top of your iPhone...'
                : 'Hold a writable NFC card near the back of your device...';
      });

      await NfcManager.instance.startSession(
        pollingOptions: {NfcPollingOption.iso14443},
        onDiscovered: (NfcTag tag) async {
          try {
            final ndef = Ndef.from(tag);
            if (ndef == null) {
              throw Exception('This tag does not support NDEF');
            }
            if (!ndef.isWritable) {
              throw Exception('This tag is not writable');
            }

            final text = _writeTextController.text;
            // NDEF Text Record (see NFC Forum Text Record Type Definition)
            final languageCode = 'en';
            final payload = Uint8List.fromList([
              languageCode.length,
              ...languageCode.codeUnits,
              ...text.codeUnits,
            ]);
            final textRecord = NdefRecord(
              typeNameFormat: TypeNameFormat.wellKnown,
              type: Uint8List.fromList('T'.codeUnits),
              identifier: Uint8List(0),
              payload: payload,
            );
            final message = NdefMessage(records: [textRecord]);
            await ndef.write(message: message);

            setState(() {
              _status = 'Data written successfully to NFC card!';
            });
            await NfcManager.instance.stopSession();
          } catch (e) {
            setState(() {
              _status = 'Error writing to card: $e';
            });
            await NfcManager.instance.stopSession();
          } finally {
            setState(() {
              _isScanning = false;
            });
          }
        },
      );
    } catch (e) {
      setState(() {
        _isScanning = false;
        _status = 'Error starting NFC write: $e';
      });
    }
  }

  @override
  void initState() {
    super.initState();
    _checkNfcAvailability();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('NFC Reader/Writer')),
      body: Center(
        child:
            isNfcAvailable
                ? Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: <Widget>[
                    Text('Status is $_status'),
                    ElevatedButton(
                      onPressed: () => startRead(context),
                      child: Text('Read NFC Tag'),
                    ),
                    SizedBox(height: 20),
                    TextField(controller: _writeTextController),
                    ElevatedButton(
                      onPressed: () => _startNFCWrite(),
                      child: Text('Write to NFC Tag'),
                    ),
                  ],
                )
                : Text('NFC not available in this device'),
      ),
    );
  }
}
