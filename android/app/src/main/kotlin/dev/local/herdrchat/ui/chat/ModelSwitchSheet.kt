package dev.local.herdrchat.ui.chat

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.selection.selectable
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.tooling.preview.Preview
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.local.herdrchat.chat.ModelSwitchController
import dev.local.herdrchat.chat.ModelSwitchState
import dev.local.herdrchat.chat.SettingChange
import dev.local.herdrchat.chat.switchFailureReason
import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.net.ModelChoice
import dev.local.herdrchat.ui.AppSheet
import dev.local.herdrchat.ui.CardAction
import dev.local.herdrchat.ui.ErrorCard
import dev.local.herdrchat.ui.RadioMark
import dev.local.herdrchat.ui.SkeletonArea
import dev.local.herdrchat.ui.SkeletonBar
import dev.local.herdrchat.ui.pillGlass
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.HerdrTheme
import dev.local.herdrchat.ui.theme.S
import kotlinx.coroutines.CancellationException
import kotlin.math.roundToInt

/** 弹窗里那几项模型取到了没有。 */
private sealed interface Choices {
    data object Loading : Choices

    data class Loaded(val models: List<ModelChoice>) : Choices

    data class Failed(val reason: String) : Choices
}

/**
 * 切换模型与 effort 的弹窗连同它的取数（model-effort-picker 03 / 04）：打开时取一次可选项。[blocked] 非空 = 整体不可点
 * 并写这句原因。
 */
@Composable
fun ModelSwitchDrawer(
    controller: ModelSwitchController,
    agent: Agent,
    state: ModelSwitchState,
    blocked: String?,
    onDismiss: () -> Unit,
) {
    val terminal = agent.terminal
    val pending = state.pending
    val failure = state.failure
    val onPick = { change: SettingChange -> controller.switch(terminal, change) }
    var choices by remember(terminal) { mutableStateOf<Choices>(Choices.Loading) }
    var attempt by remember(terminal) { mutableIntStateOf(0) }
    LaunchedEffect(terminal, attempt) {
        choices = Choices.Loading
        choices = try {
            Choices.Loaded(controller.options(terminal))
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            Choices.Failed(switchFailureReason(e))
        }
    }
    AppSheet(onDismiss) {
        Column(Modifier.fillMaxWidth().testTag(MODEL_SWITCH_TAG).padding(start = 18.dp, end = 18.dp, bottom = 22.dp)) {
            Text("模型与 effort", fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = C.T1)
            Text(
                blocked ?: "换模型会重读全部上下文；选的模型和 effort 也会成为新会话的默认。",
                Modifier.padding(top = 4.dp, bottom = 6.dp),
                fontSize = 11.5.sp,
                color = C.T2,
            )
            when (val loaded = choices) {
                Choices.Loading -> SkeletonArea("可选模型加载中…", Modifier.fillMaxWidth()) {
                    repeat(4) { SkeletonBar(Modifier.padding(vertical = 3.dp).fillMaxWidth(), height = 44.dp, raised = true) }
                }
                is Choices.Failed ->
                    ErrorCard(loaded.reason, action = CardAction("重试") { attempt++ }, compact = true)
                is Choices.Loaded -> {
                    loaded.models.forEach { choice ->
                        val change = SettingChange.Model(choice.alias)
                        ModelRow(
                            choice,
                            selected = choice.model == agent.model,
                            switching = pending == change,
                            enabled = blocked == null && pending == null && choice.alias.isNotEmpty(),
                            failure = failure?.takeIf { it.change == change }?.reason,
                            unconfirmed = state.unconfirmed?.change == change,
                            onClick = { onPick(change) },
                        )
                    }
                    // 当前模型不在可选之列时不知道它支持哪几档，不出滑动条
                    val model = loaded.models.firstOrNull { it.model == agent.model }
                    if (model != null && model.efforts.isNotEmpty()) {
                        val sending = (pending as? SettingChange.Effort)?.level
                        val unconfirmed = (state.unconfirmed?.change as? SettingChange.Effort)?.level
                        EffortSlider(
                            model.efforts,
                            level = sending ?: unconfirmed
                                ?: agent.effort.ifEmpty { model.savedEffort.ifEmpty { model.defaultEffort } },
                            enabled = blocked == null && pending == null,
                            switching = sending != null,
                            unconfirmed = unconfirmed != null,
                            failure = failure?.takeIf { it.change is SettingChange.Effort }?.reason,
                            onPick = { onPick(SettingChange.Effort(it)) },
                        )
                    }
                }
            }
        }
    }
}

/** 单选行，同新建面板的空间行；正在切的那行记号换成转圈，没换成的在名字下写原因。 */
@Composable
private fun ModelRow(
    choice: ModelChoice,
    selected: Boolean,
    switching: Boolean,
    enabled: Boolean,
    failure: String?,
    unconfirmed: Boolean = false,
    onClick: () -> Unit,
) {
    Row(
        Modifier
            .fillMaxWidth()
            .padding(vertical = 3.dp)
            .pillGlass(S.confirmChoice)
            .selectable(selected = selected, enabled = enabled, role = Role.RadioButton, onClick = onClick)
            .padding(horizontal = 12.dp, vertical = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(S.gapInline),
    ) {
        Column(Modifier.weight(1f)) {
            Text(
                choice.name,
                fontSize = 14.5.sp,
                color = if (selected) C.Tint else C.T1,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (choice.alias.isEmpty()) Text("当前", fontSize = 11.5.sp, color = C.T2)
            if (unconfirmed) Text("已发送，未确认", fontSize = 11.5.sp, color = C.T2)
            if (failure != null) Text(failure, fontSize = 11.5.sp, color = C.T2)
        }
        Box(Modifier.size(16.dp), contentAlignment = Alignment.Center) {
            if (switching) {
                CircularProgressIndicator(
                    Modifier.size(16.dp).testTag(MODEL_SWITCHING_TAG),
                    strokeWidth = 2.dp,
                    color = C.Tint,
                )
            } else {
                RadioMark(selected)
            }
        }
    }
}

/**
 * effort 分档滑动条：一档一个停靠点，松手才发，松在原档不发。[level] 空 = 不知道现在是哪一档。
 */
@Composable
internal fun EffortSlider(
    levels: List<String>,
    level: String,
    enabled: Boolean,
    onPick: (String) -> Unit,
    switching: Boolean = false,
    unconfirmed: Boolean = false,
    failure: String? = null,
) {
    // 拖动中、以及刚松手还没进入「切换中」时的位置；会话的值一变就作废
    var dragged by remember(level, switching, failure) { mutableStateOf<Int?>(null) }
    val at = dragged ?: levels.indexOf(level)
    val shown = levels.getOrNull(at)
    Column(Modifier.fillMaxWidth().padding(top = 10.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(S.gapInline)) {
            Text("Effort", fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = C.T1)
            if (shown == null) Text("当前档位未知", fontSize = 11.5.sp, color = C.T2)
            if (switching) {
                CircularProgressIndicator(
                    Modifier.size(12.dp).testTag(EFFORT_SWITCHING_TAG),
                    strokeWidth = 1.5.dp,
                    color = C.Tint,
                )
            }
        }
        Slider(
            value = at.coerceAtLeast(0).toFloat(),
            onValueChange = { dragged = it.roundToInt() },
            onValueChangeFinished = {
                val picked = dragged?.let(levels::getOrNull)
                if (picked == null || picked == level) dragged = null else onPick(picked)
            },
            modifier = Modifier.testTag(EFFORT_SLIDER_TAG),
            enabled = enabled,
            valueRange = 0f..(levels.size - 1).coerceAtLeast(1).toFloat(),
            steps = (levels.size - 2).coerceAtLeast(0),
            colors = SliderDefaults.colors(thumbColor = C.Tint, activeTrackColor = C.Tint),
        )
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
            levels.forEach { name ->
                Text(name, fontSize = 11.5.sp, color = if (name == shown) C.Tint else C.T2)
            }
        }
        val notes = listOfNotNull(
            "已发送，未确认".takeIf { unconfirmed },
            "max 只对当前会话有效".takeIf { shown == "max" },
            failure,
        )
        notes.forEach { Text(it, Modifier.padding(top = 4.dp), fontSize = 11.5.sp, color = C.T2) }
    }
}

const val EFFORT_SLIDER_TAG = "effort-slider"
const val EFFORT_SWITCHING_TAG = "effort-switching"
const val MODEL_SWITCH_TAG = "model-switch-sheet"
const val MODEL_SWITCHING_TAG = "model-switching"

@Preview(widthDp = 390)
@Composable
internal fun EffortSliderPreview() {
    HerdrTheme {
        Column(Modifier.background(C.Sheet).padding(16.dp)) {
            EffortSlider(listOf("low", "medium", "high", "xhigh", "max"), "max", enabled = true, onPick = {}, unconfirmed = true)
        }
    }
}

// —— Roborazzi 基线：选中 / 正在切 / 没换成 ——

@Preview(widthDp = 390)
@Composable
internal fun ModelRowsPreview() {
    HerdrTheme {
        Column(Modifier.background(C.Sheet).padding(16.dp)) {
            ModelRow(ModelChoice("", "opus-4-8", "Opus 4.8"), selected = true, switching = false, enabled = false, failure = null) {}
            ModelRow(ModelChoice("opus", "opus-5-6", "Opus 5.6"), selected = false, switching = true, enabled = false, failure = null) {}
            ModelRow(
                ModelChoice("sonnet", "sonnet-5-6", "Sonnet 5.6"),
                selected = false,
                switching = false,
                enabled = true,
                failure = "没能确认换成没有。到 Mac 上看一眼",
            ) {}
        }
    }
}
