import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:jhentai/src/widget/native_window_scaffold.dart';
import 'package:get/get.dart';
import 'package:html/dom.dart' as dom;
import 'package:jhentai/src/extension/get_logic_extension.dart';
import 'package:jhentai/src/extension/widget_extension.dart';
import 'package:jhentai/src/model/gallery_comment.dart';
import 'package:jhentai/src/network/eh_request.dart';
import 'package:jhentai/src/pages/details/details_page_logic.dart';
import 'package:jhentai/src/pages/details/comment/eh_comment.dart';
import 'package:jhentai/src/utils/toast_util.dart';
import 'package:jhentai/src/widget/eh_wheel_speed_controller.dart';

import '../../../mixin/login_required_logic_mixin.dart';
import '../../../service/local_block_rule_service.dart';
import '../../../mixin/scroll_to_top_logic_mixin.dart';
import '../../../setting/user_setting.dart';
import '../../../utils/eh_spider_parser.dart';
import '../../../utils/uuid_util.dart';
import '../../../widget/eh_comment_dialog.dart';
import '../../../widget/native_glass_rail.dart';
import '../../../widget/native_window_chrome.dart';

class CommentPage extends StatefulWidget {
  const CommentPage({Key? key}) : super(key: key);

  @override
  _CommentPageState createState() => _CommentPageState();
}

class _CommentPageState extends State<CommentPage> with LoginRequiredMixin {
  late List<GalleryComment> comments = Get.arguments;
  late bool disableButtons = comments.any((comment) => comment.fromMe);

  final ScrollController _scrollController = ScrollController();
  final ValueNotifier<bool> _pastReturnThreshold = ValueNotifier(false);
  final ValueNotifier<bool> _movingTowardTop = ValueNotifier(false);

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_updateReturn);
  }

  void _updateReturn() {
    if (!_scrollController.hasClients) return;
    final offset = _scrollController.position.extentBefore;
    _pastReturnThreshold.value = offset > (_pastReturnThreshold.value ? 100 : 140);
  }

  void _scrollToTop() {
    if (!_scrollController.hasClients) return;
    _scrollController.animateTo(
      _scrollController.position.minScrollExtent,
      duration: const Duration(milliseconds: 400),
      curve: Curves.ease,
    );
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _pastReturnThreshold.dispose();
    _movingTowardTop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return NativeWindowScaffold(
      appBar: AppBar(title: Text('allComments'.tr)),
      scrollsUnderHeader: true,
      railFloatingAction: GlassRailButton('addComment', 'plus', 'newComment'.tr, _handleTapAddCommentButton, icon: Icons.add),
      floatingActionButton: FloatingActionButton(
          key: const ValueKey('add-gallery-comment'),
          heroTag: null,
          tooltip: 'newComment'.tr,
          onPressed: _handleTapAddCommentButton,
          child: const Icon(Icons.add)),
      body: Stack(
        fit: StackFit.expand,
        children: [
          _buildList(),
          Positioned(
            right: 0,
            bottom: 0,
            child: AnimatedBuilder(
              animation: Listenable.merge([_pastReturnThreshold, _movingTowardTop]),
              builder: (_, __) => Obx(() {
                final permitted = scrollToTopPrefersVisible(movingTowardTop: _movingTowardTop.value);
                return NativeWindowScrollToTop(
                  visible: _pastReturnThreshold.value && permitted,
                  nativeRailOnly: true,
                  onPressed: _scrollToTop,
                  child: const SizedBox.shrink(),
                );
              }),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildList() => NotificationListener<UserScrollNotification>(
        onNotification: (notification) {
          if (notification.depth == 0 && notification.direction != ScrollDirection.idle) {
            _movingTowardTop.value = notification.direction == ScrollDirection.forward;
          }
          return false;
        },
        child: EHWheelSpeedController(
          controller: _scrollController,
          child: Builder(
              builder: (context) => ListView(
                    padding: NativeHeaderInset.paddingOf(context, const EdgeInsets.only(top: 6, left: 8, right: 8, bottom: 200)),
                    controller: _scrollController,
                    children: comments
                        .map(
                          (comment) => EHComment(
                            comment: comment,
                            inDetailPage: false,
                            disableButtons: disableButtons,
                            onVoted: (bool isVotingUp, String score) => onVoted(comment, isVotingUp, score),
                            handleTapUpdateCommentButton: _handleTapUpdateCommentButton,
                            onBlockUser: () => _onBlockUser(comment),
                          ).marginOnly(bottom: 4),
                        )
                        .toList(),
                  ).enableMouseDrag()),
        ),
      );

  Future<void> _handleTapAddCommentButton() async {
    if (!userSetting.hasLoggedIn()) {
      showLoginToast();
      return;
    }

    bool? success = await Get.dialog(
      EHCommentDialog(
        title: 'newComment'.tr,
        type: CommentDialogType.add,
      ),
    );

    if (success == null || success == false) {
      return;
    }

    List<GalleryComment> newComments = await ehRequest.requestDetailPage(
      galleryUrl: DetailsPageLogic.current!.state.galleryDetails?.galleryUrl.url ?? DetailsPageLogic.current!.state.gallery!.galleryUrl.url,
      parser: EHSpiderParser.detailPage2Comments,
      useCacheIfAvailable: false,
    );

    newComments = await localBlockRuleService.executeRules(newComments);

    setState(() {
      disableButtons = true;
      comments.clear();
      comments.addAll(newComments);
    });

    DetailsPageLogic.current?.update();
  }

  Future<void> onVoted(GalleryComment comment, bool isVotingUp, String score) async {
    comment.score = score;
    if (isVotingUp) {
      comment.votedUp = !comment.votedUp;
      comment.votedDown = false;
    } else {
      comment.votedDown = !comment.votedDown;
      comment.votedUp = false;
    }

    setState(() {});
    DetailsPageLogic.current!.updateSafely([DetailsPageLogic.detailsId]);
    DetailsPageLogic.current!.removeCache();
  }

  Future<void> _handleTapUpdateCommentButton(int commentId) async {
    if (!userSetting.hasLoggedIn()) {
      showLoginToast();
      return;
    }

    GalleryComment comment = comments.firstWhere((c) => c.id == commentId);

    bool? success = await Get.dialog(
      EHCommentDialog(
        title: 'updateComment'.tr,
        initText: _parseCommentText(comment.content),
        type: CommentDialogType.update,
        commentId: commentId,
      ),
    );

    if (success == null || success == false) {
      return;
    }

    List<GalleryComment> newComments = await ehRequest.requestDetailPage(
      galleryUrl: DetailsPageLogic.current!.state.galleryDetails?.galleryUrl.url ?? DetailsPageLogic.current!.state.gallery!.galleryUrl.url,
      parser: EHSpiderParser.detailPage2Comments,
      useCacheIfAvailable: false,
    );

    newComments = await localBlockRuleService.executeRules(newComments);

    setState(() {
      comments.clear();
      comments.addAll(newComments);
    });

    DetailsPageLogic.current?.update();
  }

  String _parseCommentText(dom.Element element) {
    String result = '';

    for (dom.Node node in element.nodes) {
      if (node is dom.Text) {
        result += node.text;
        continue;
      }

      if (node is! dom.Element) {
        continue;
      }

      if (node.localName == 'br') {
        result += '\n';
      }

      result += node.text;
    }

    return result;
  }

  Future<void> _onBlockUser(GalleryComment comment) async {
    await localBlockRuleService.upsertBlockRule(
      LocalBlockRule(
        groupId: newUUID(),
        target: LocalBlockTargetEnum.comment,
        attribute: LocalBlockAttributeEnum.userName,
        pattern: LocalBlockPatternEnum.equal,
        expression: comment.username!,
      ),
    );
    if (comment.userId != null) {
      await localBlockRuleService.upsertBlockRule(
        LocalBlockRule(
          groupId: newUUID(),
          target: LocalBlockTargetEnum.comment,
          attribute: LocalBlockAttributeEnum.userId,
          pattern: LocalBlockPatternEnum.equal,
          expression: comment.userId!.toString(),
        ),
      );
    }

    comments = await localBlockRuleService.executeRules(comments);

    setState(() {});
    toast('success'.tr);
  }
}
