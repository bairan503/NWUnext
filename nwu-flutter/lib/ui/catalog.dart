import 'package:flutter/widgets.dart';

import 'widgets.dart';

typedef Service = (String, String, IconData, String);
const groups = ['课程与教学', '学业与培养', '考试与事务'];
// The launcher and navigation rail share one ordering and route identifier.
const catalog = <Service>[
  ('home', '首页', Icons.space_dashboard_outlined, ''),
  ('table', '课程表', Icons.calendar_today_outlined, '课程与教学'),
  ('selection', '选课', Icons.menu_book_outlined, '课程与教学'),
  ('pre', '预选结果查询', Icons.playlist_add_check_rounded, '课程与教学'),
  ('courses', '全校开课查询', Icons.manage_search_rounded, '课程与教学'),
  ('calendar', '查看校历', Icons.calendar_month_outlined, '课程与教学'),
  ('evaluation', '教学评教', Icons.fact_check_outlined, '课程与教学'),
  ('grades', '我的成绩', Icons.bar_chart_rounded, '学业与培养'),
  ('alerts', '我的预警', Icons.notifications_none_rounded, '学业与培养'),
  ('plan', '培养计划', Icons.rule_folder_outlined, '学业与培养'),
  ('thesis', '毕业论文', Icons.article_outlined, '学业与培养'),
  ('replace', '课程替代申请', Icons.swap_horiz_rounded, '学业与培养'),
  ('credits', '学生学分认定', Icons.verified_outlined, '学业与培养'),
  ('makeup', '补考报名', Icons.edit_calendar_outlined, '考试与事务'),
  ('delay', '缓考申请', Icons.more_time_rounded, '考试与事务'),
  ('retake', '重修报名', Icons.history_rounded, '考试与事务'),
  ('rooms', '教室借用', Icons.meeting_room_outlined, '考试与事务'),
  ('confirm', '教师补课确认', Icons.event_available_outlined, '考试与事务'),
  ('profile', '个人信息', Icons.badge_outlined, '考试与事务'),
  ('settings', '程序设置', Icons.settings_outlined, ''),
];
const formKeys = {
  'thesis',
  'replace',
  'makeup',
  'delay',
  'retake',
  'credits',
  'rooms',
  'confirm',
};
