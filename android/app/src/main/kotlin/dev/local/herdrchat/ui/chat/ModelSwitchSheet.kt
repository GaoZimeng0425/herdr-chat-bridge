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
import dev.local.herdrchat.chat.ModelSwitching
import dev.local.herdrchat.chat.SwitchFailure
import dev.local.herdrchat.chat.switchFailureReason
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

/** 弹窗里那几项模型取到了没有。 */
private sealed interface Choices {
    data object Loading : Choices

    data class Loaded(val models: List<ModelChoice>) : Choices

    data class Failed(val reason: String) : Choices
}

/**
 * 切换模型的弹窗连同它的取数（model-effort-picker 03）：打开时取一次可选项。切换由调用方发起（关掉弹窗不打断它）。
 * [current] = 这条会话此刻的模型（Agent.model）；[blocked] 非空 = 整体不可点并写这句原因。
 */
@Composable
fun ModelSwitchDrawer(
    terminal: String,
    models: ModelSwitching,
    current: String,
    pending: String?,
    failure: SwitchFailure?,
    blocked: String?,
    onPick: (alias: String) -> Unit,
    onDismiss: () -> Unit,
) {
    var choices by remember(terminal) { mutableStateOf<Choices>(Choices.Loading) }
    var attempt by remember(terminal) { mutableIntStateOf(0) }
    LaunchedEffect(terminal, attempt) {
        choices = Choices.Loading
        choices = try {
            Choices.Loaded(models.options(terminal))
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            Choices.Failed(switchFailureReason(e))
        }
    }
    AppSheet(onDismiss) {
        Column(Modifier.fillMaxWidth().testTag(MODEL_SWITCH_TAG).padding(start = 18.dp, end = 18.dp, bottom = 22.dp)) {
            Text("切换模型", fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = C.T1)
            Text(
                blocked ?: "换模型会重读全部上下文；选的模型也会成为新会话的默认。",
                Modifier.padding(top = 4.dp, bottom = 6.dp),
                fontSize = 11.5.sp,
                color = C.T2,
            )
            when (val state = choices) {
                Choices.Loading -> SkeletonArea("可选模型加载中…", Modifier.fillMaxWidth()) {
                    repeat(4) { SkeletonBar(Modifier.padding(vertical = 3.dp).fillMaxWidth(), height = 44.dp, raised = true) }
                }
                is Choices.Failed ->
                    ErrorCard(state.reason, action = CardAction("重试") { attempt++ }, compact = true)
                is Choices.Loaded -> state.models.forEach { choice ->
                    ModelRow(
                        choice,
                        selected = choice.model == current,
                        switching = pending != null && pending == choice.alias,
                        enabled = blocked == null && pending == null && choice.alias.isNotEmpty(),
                        failure = failure?.takeIf { it.alias == choice.alias }?.reason,
                        onClick = { onPick(choice.alias) },
                    )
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

const val MODEL_SWITCH_TAG = "model-switch-sheet"
const val MODEL_SWITCHING_TAG = "model-switching"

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
