import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/models/parent_link_model.dart';
import '../../providers/parent_token_provider.dart';
import 'parent_teacher_chat_modal.dart';

/// Velinin bir öğretmenle sohbetini açar.
///
/// Mesajlar sekmesi, çocuk ayrıntısı ve bildirim merkezi aynı yolu
/// kullanır. Google girişi yoksa sohbet açılmaz, neden söylenir.
Future<void> veliSohbetiAc(
  BuildContext context,
  WidgetRef ref, {
  required ParentLinkModel cocuk,
  required String teacherUid,
  required String ad,
  String meetingDay = '',
  String meetingTime = '',
}) async {
  final identity = ref.read(parentAuthServiceProvider).currentIdentity;
  if (identity == null) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Mesaj göndermek için Google ile giriş yapmalısınız.'),
        backgroundColor: Colors.orange,
      ),
    );
    return;
  }
  await ParentTeacherChatModal.show(
    context,
    classCloudId: cocuk.classCloudId,
    studentCloudId: cocuk.studentCloudId,
    studentName: cocuk.studentName,
    parentUserId: identity.uid,
    selfName: cocuk.parentName,
    selfUid: identity.uid,
    asTeacher: false,
    counterpartName: ad,
    teacherUid: teacherUid,
    meetingDay: meetingDay,
    meetingTime: meetingTime,
  );
}
