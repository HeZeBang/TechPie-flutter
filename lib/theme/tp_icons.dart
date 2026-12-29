import 'package:flutter/material.dart' show Icons;
import 'package:flutter/widgets.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

/// Unified thin-stroke iconography for TechPie content surfaces.
///
/// Backed by pure-Dart `flutter_lucide` (annotated `@staticIconProvider` so
/// release builds tree-shake unused glyphs cleanly and OHOS needs no native
/// plugin). iOS native navigation bars and tab bars retain SF Symbols.
@staticIconProvider
abstract final class TpIcons {
  // Primary navigation tabs.
  static const IconData home = LucideIcons.house;
  static const IconData schedule = LucideIcons.calendar_days;
  static const IconData deadlines = LucideIcons.clock;
  static const IconData profile = LucideIcons.user;
  static const IconData settings = LucideIcons.settings;

  // Campus features & quick actions.
  static const IconData campusCard = LucideIcons.credit_card;
  static const IconData wallet = LucideIcons.wallet;
  static const IconData qrCode = LucideIcons.qr_code;
  static const IconData scan = LucideIcons.scan_line;
  static const IconData flashOn = LucideIcons.zap;
  static const IconData flashOff = LucideIcons.zap_off;
  static const IconData image = LucideIcons.image;
  static const IconData recordings = LucideIcons.video;
  static const IconData classroom = LucideIcons.monitor;
  static const IconData building = LucideIcons.building;
  static const IconData gym = LucideIcons.dumbbell;
  static const IconData activities = LucideIcons.layout_grid;
  static const IconData watch = LucideIcons.watch;
  static const IconData more = LucideIcons.ellipsis;
  static const IconData allowance = LucideIcons.award;
  static const IconData course = LucideIcons.book_open;
  static const IconData graduation = LucideIcons.graduation_cap;
  static const IconData briefcase = LucideIcons.briefcase;
  static const IconData studyPlan = LucideIcons.list_checks;
  static const IconData luggage = LucideIcons.luggage;
  static const IconData pnpMinor = LucideIcons.layers;
  static const IconData print = LucideIcons.printer;
  static const IconData share = LucideIcons.share_2;
  static const IconData folder = LucideIcons.folder;
  static const IconData attach = LucideIcons.paperclip;
  static const IconData send = LucideIcons.send;
  static const IconData expandMore = LucideIcons.chevron_down;
  static const IconData expandLess = LucideIcons.chevron_up;
  static const IconData trophy = LucideIcons.trophy;
  static const IconData circleDot = LucideIcons.circle_dot;
  static const IconData gitBranch = LucideIcons.git_branch;
  static const IconData counseling = LucideIcons.hand_heart;
  static const IconData library = LucideIcons.library_big;
  static const IconData courseBench = LucideIcons.star;
  static const IconData star = LucideIcons.star;
  static const IconData thumbsUp = LucideIcons.thumbs_up;
  static const IconData thumbsDown = LucideIcons.thumbs_down;
  static const IconData reply = LucideIcons.reply;
  static const IconData messageCircle = LucideIcons.message_circle;
  static const IconData sortAsc = LucideIcons.arrow_up_down;
  static const IconData userCheck = LucideIcons.user_check;

  // Recording player.
  static const IconData play = LucideIcons.play;
  static const IconData pause = LucideIcons.pause;
  static const IconData volume = LucideIcons.volume_2;
  static const IconData muted = LucideIcons.volume_x;
  static const IconData fastForward = LucideIcons.chevrons_right;
  static const IconData fullscreen = LucideIcons.maximize;
  static const IconData fullscreenExit = LucideIcons.minimize;
  static const IconData pictureInPicture = LucideIcons.picture_in_picture_2;
  static const IconData captions = LucideIcons.captions;
  static const IconData captionsOff = LucideIcons.captions_off;
  static const IconData unlock = LucideIcons.lock_open;
  static const IconData bookmark = LucideIcons.bookmark;
  static const IconData addBookmark = LucideIcons.bookmark_plus;
  static const IconData arrowLeft = LucideIcons.arrow_left;
  static const IconData arrowRight = LucideIcons.arrow_right;
  static const IconData speed = LucideIcons.gauge;
  static const IconData zoomIn = LucideIcons.zoom_in;
  static const IconData zoomOut = LucideIcons.zoom_out;
  static const IconData sidebarRight = LucideIcons.panel_right;

  // Account, privacy & settings.
  static const IconData login = LucideIcons.log_in;
  static const IconData logout = LucideIcons.log_out;
  static const IconData linkedAccounts = LucideIcons.link;
  static const IconData sync = LucideIcons.cloud;
  static const IconData cloudOff = LucideIcons.cloud_off;
  static const IconData refresh = LucideIcons.refresh_cw;
  static const IconData privacy = LucideIcons.shield;
  static const IconData eye = LucideIcons.eye;
  static const IconData eyeOff = LucideIcons.eye_off;
  static const IconData lock = LucideIcons.lock;
  static const IconData bell = LucideIcons.bell;
  static const IconData bellRing = LucideIcons.bell_ring;
  static const IconData palette = LucideIcons.palette;
  static const IconData sun = LucideIcons.sun;
  static const IconData moon = LucideIcons.moon;
  static const IconData amoled = LucideIcons.eclipse;
  static const IconData smartphone = LucideIcons.smartphone;
  static const IconData globe = LucideIcons.globe;
  static const IconData sliders = LucideIcons.sliders_horizontal;

  // Common actions & metadata.
  static const IconData chevronRight = LucideIcons.chevron_right;
  static const IconData chevronLeft = LucideIcons.chevron_left;
  static const IconData add = LucideIcons.plus;
  static const IconData check = LucideIcons.check;
  static const IconData checkCircle = LucideIcons.circle_check;
  static const IconData circle = LucideIcons.circle;
  static const IconData selectAll = LucideIcons.check_check;
  static const IconData deselect = LucideIcons.list_x;
  static const IconData invertSelection = LucideIcons.bring_to_front;
  static const IconData unfoldMore = LucideIcons.chevrons_up_down;
  static const IconData undo = LucideIcons.undo_2;
  static const IconData imagePlus = LucideIcons.image_plus;
  static const IconData close = LucideIcons.x;
  static const IconData delete = LucideIcons.trash;
  static const IconData edit = LucideIcons.pencil;
  static const IconData externalLink = LucideIcons.external_link;
  static const IconData feedback = LucideIcons.message_square;
  static const IconData info = LucideIcons.info;
  static const IconData code = LucideIcons.code;
  static const IconData bug = LucideIcons.bug;
  static const IconData location = LucideIcons.map_pin;
  static const IconData document = LucideIcons.file_text;
  static const IconData download = LucideIcons.download;
  static const IconData filter = LucideIcons.list_filter;
  static const IconData search = LucideIcons.search;
  static const IconData calendar = LucideIcons.calendar;
  static const IconData calendarPlus = LucideIcons.calendar_plus;
  static const IconData calendarCheck = LucideIcons.calendar_check;
  static const IconData sparkles = LucideIcons.sparkles;
  static const IconData activity = LucideIcons.activity;
  static const IconData clock = LucideIcons.clock;
  static const IconData copy = LucideIcons.copy;
  static const IconData repeat = LucideIcons.repeat;
  static const IconData help = LucideIcons.info;
  static const IconData unlink = Icons.link_off;
  static const IconData alertCircle = LucideIcons.circle_exclamation_point;
  static const IconData warning = LucideIcons.triangle_exclamation_point;
  static const IconData inbox = LucideIcons.inbox;
  static const IconData command = LucideIcons.command;
  static const IconData wifiOff = LucideIcons.wifi_off;

  // Desktop sidebar chrome.
  static const IconData sidebar = LucideIcons.panel_left;
  static const IconData sidebarCollapse = LucideIcons.panel_left_close;
  static const IconData sidebarExpand = LucideIcons.panel_left_open;

  // Home dashboard editing & layout customization.
  static const IconData dragHandle = LucideIcons.grip_vertical;
  static const IconData dragHandleHorizontal = LucideIcons.grip_horizontal;
  static const IconData minus = LucideIcons.minus;
  static const IconData reset = LucideIcons.rotate_ccw;
  static const IconData arrowUp = LucideIcons.arrow_up;
  static const IconData arrowDown = LucideIcons.arrow_down;
  static const IconData swapColumns = LucideIcons.arrow_left_right;
  static const IconData dashboard = LucideIcons.layout_dashboard;
}
