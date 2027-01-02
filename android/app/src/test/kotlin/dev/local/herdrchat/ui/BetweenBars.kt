package dev.local.herdrchat.ui

import androidx.compose.ui.test.TouchInjectionScope
import androidx.compose.ui.test.junit4.ComposeTestRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.swipeDown
import androidx.compose.ui.test.swipeUp
import androidx.compose.ui.unit.dp

// 会话页的消息列表铺在顶栏与底部区底下（frosted-chat）：列表节点的上下沿已经不是消息露出来的上下沿，
// 整节点高的滑动会从输入框上起手。这里是避开两条栏的滑动与下沿取法

/** 在两条栏之间从上往下拖（往更早翻）。 */
internal fun TouchInjectionScope.swipeDownBetweenBars() = swipeDown(startY = 80.dp.toPx(), endY = bottom - 150.dp.toPx())

/** 在两条栏之间从下往上拖（往末尾翻）。 */
internal fun TouchInjectionScope.swipeUpBetweenBars() = swipeUp(startY = bottom - 150.dp.toPx(), endY = 80.dp.toPx())

/** 消息露出来的下沿 = 底部区的顶边。 */
internal fun ComposeTestRule.messagesBottom(): Float = onNodeWithTag(BOTTOM_AREA_TAG).fetchSemanticsNode().boundsInRoot.top
