interface LumenDisplayPattern {
  pattern: RegExp;
  render: (parts: RegExpExecArray, lookup: (source: string) => string) => string;
}

const LUMEN_NAME_PREFIXES: Record<string, string> = {
  '已导入字体': 'Font imported', '已选中图层': 'Layer selected', '正在调整': 'Editing', '当前图层': 'Current layer',
  '已移动图层': 'Layer moved', '已追加图层': 'Layer added', '已新建透明图层': 'Transparent layer created',
  '图层已锁定，无法修改显隐': 'Layer locked; visibility cannot be changed', '图层显隐已更新': 'Layer visibility updated',
  '图层已锁定，无法修改透明度': 'Layer locked; opacity cannot be changed', '图层锁定状态已切换': 'Layer lock changed',
  '图层已锁定，无法切换混合模式': 'Layer locked; blend mode cannot be changed', '图层名称已更新': 'Layer renamed',
  '已复制图层': 'Layer duplicated', '已删除图层': 'Layer deleted', '已调整图层顺序': 'Layer order updated',
  '已从其他设备接续': 'Continued from another device', '已恢复本地会话': 'Local session restored', '最近素材': 'Recent photo'
};
const LUMEN_ERROR_PREFIXES: Record<string, string> = {
  '素材列表暂时无法读取': 'Photo list unavailable', '本地任务恢复失败': 'Local task restore failed',
  '任务列表无法读取': 'Task list unavailable', '结果交付仍失败': 'Result delivery still failed', '结果交付失败': 'Result delivery failed',
  '处理失败': 'Processing failed', '任务恢复失败': 'Task restore failed', '重新处理失败': 'Reprocessing failed',
  '无法停止任务': 'Could not stop task', '无法暂停任务': 'Could not pause task', '无法继续精调': 'Could not continue editing',
  '已接收素材准备失败': 'Received photo preparation failed', '重新计算失败': 'Recalculation failed', '素材准备失败': 'Photo preparation failed',
  '任务创建失败': 'Task creation failed', '候选重算失败': 'Candidate recalculation failed', '延时重算失败': 'Timelapse recalculation failed',
  '项目复制失败': 'Project duplication failed', '重命名失败': 'Rename failed', '项目删除失败': 'Project deletion failed',
  '项目已删除，关联清理待重试': 'Project deleted; related cleanup needs a retry',
  '项目正文仍保留，删除请求待重试': 'Project data retained; deletion needs a retry',
  '删除状态暂时无法确认，删除请求待重试': 'Deletion status is uncertain; retry is required',
  '无法读取项目删除状态': 'Could not read the project deletion status'
};

/** 仅匹配完整展示模板；文件名、用户名称与自由文本作为参数原样保留。 */
const LUMEN_DISPLAY_PATTERNS: LumenDisplayPattern[] = [
  { pattern: /^将升级 (\d+) 个图层配方$/, render: (p) => `${p[1]} layer recipes will be upgraded` },
  { pattern: /^(\d+) 位容器，当前有效精度 (\d+) 位；内嵌 sRGB，不会恢复已丢失的色阶。$/, render: (p) => `${p[1]}-bit container with ${p[2]}-bit effective precision; embedded sRGB. Lost tonal levels cannot be recovered.` },
  { pattern: /^(\d+)–(\d+) 张已显影照片$/, render: (p) => `${p[1]}–${p[2]} developed photos` },
  { pattern: /^(\d+)–(\d+) 张(.+)$/, render: (p, t) => `${p[1]}–${p[2]} ${t(p[3])}` },
  { pattern: /^全部可见图层 · (.+)$/, render: (p) => `All visible layers · ${p[1]}` },
  { pattern: /^(\d+)\/(\d+) · 最多保留 (\d+) 步$/, render: (p) => `${p[1]}/${p[2]} · up to ${p[3]} steps` },
  { pattern: /^继续后将移除后面的 (\d+) 个步骤。$/, render: (p) => `Continuing will remove the following ${p[1]} steps.` },
  { pattern: /^历史 (\d+\/\d+)$/, render: (p) => `History ${p[1]}` },
  { pattern: /^编辑步骤 (\d+)$/, render: (p) => `Edit step ${p[1]}` },
  { pattern: /^(曝光|亮度|对比度|色温|色调|饱和度|图层透明度|缩放|旋转|Orton 柔光|高光扩散|渐变平滑|边缘裁剪|LUT 强度|蒙版密度|画布缩放)：([-+\d.]+(?:%|°| EV)?)$/, render: (p, t) => `${t(p[1])}: ${p[2]}` },
  { pattern: /^位置：(-?\d+), (-?\d+)$/, render: (p) => `Position: ${p[1]}, ${p[2]}` },
  { pattern: /^已设为 ([\d.]+):([\d.]+) 比例$/, render: (p) => `Aspect ratio set to ${p[1]}:${p[2]}` },
  { pattern: /^已剪贴到“(.*)”的透明范围$/, render: (p) => `Clipped to the alpha of “${p[1]}”` },
  { pattern: /^已恢复 (\d+) 条有效订阅记录$/, render: (p) => `Restored ${p[1]} valid subscriptions` },
  { pattern: /^已(保存|应用|导入|导出|创建)“(.*)”$/, render: (p, t) => `${t(p[1])}: “${p[2]}”` },
  { pattern: /^“(.*)”已在本地，已直接应用$/, render: (p) => `“${p[1]}” is already local and has been applied` },
  { pattern: /^已导入并应用“(.*)”$/, render: (p) => `Imported and applied “${p[1]}”` },
  { pattern: /^已同步 (\d+) 个同组图层(?:，跳过 (\d+) 个)?$/, render: (p) => `Synced ${p[1]} layers in the group${p[2] ? `; skipped ${p[2]}` : ''}` },
  { pattern: /^已移动 (\d+) 个图层$/, render: (p) => `Moved ${p[1]} layers` },
  { pattern: /^已选择 (\d+) 个图层$/, render: (p) => `Selected ${p[1]} layers` },
  { pattern: /^已(左对齐|右对齐|水平居中|顶部对齐|垂直居中|底部对齐|水平分布|垂直分布) (\d+) 个图层$/, render: (p, t) => `${t(p[1])}: ${p[2]} layers` },
  { pattern: /^已从当前节点继续，移除 (\d+) 个未来步骤$/, render: (p) => `Continued from this step; removed ${p[1]} later steps` },
  { pattern: /^已回到历史记录 (\d+)\/(\d+)$/, render: (p) => `Restored history ${p[1]}/${p[2]}` },
  { pattern: /^需要重新定位 (\d+) 项原片\/外部素材$/, render: (p) => `Relocate ${p[1]} original or external photos` },
  { pattern: /^已创建 (\d+) × (\d+) 空白项目$/, render: (p) => `Created a ${p[1]} × ${p[2]} blank project` },
  { pattern: /^已用 (.*) 创建编辑项目$/, render: (p) => `Created an editing project from ${p[1]}` },
  { pattern: /^(图库|文件|剪贴板|分享素材|RAW)导入成功：(.*)$/, render: (p, t) => `${t(p[1])} import complete: ${p[2]}` },
  { pattern: /^已选择“(.*)”，下一笔将使用对齐后的源帧像素$/, render: (p) => `Selected “${p[1]}”. The next stroke uses its aligned pixels.` },
  { pattern: /^正在从“(.*)”混入对齐后的源帧像素$/, render: (p) => `Blending aligned pixels from “${p[1]}”` },
  { pattern: /^已从“(.*)”混入 (\d+) 个像素；提交前仍可撤销$/, render: (p) => `Blended ${p[2]} pixels from “${p[1]}”; undo is available before saving` },
  { pattern: /^已撤销一笔，剩余 (\d+) 笔$/, render: (p) => `Stroke undone; ${p[1]} strokes remain` },
  { pattern: /^已提交 (\d+) 笔来源帧像素，可使用项目撤销恢复$/, render: (p) => `Saved ${p[1]} source frame strokes. Use project Undo to restore.` },
  { pattern: /^已移入“(.*)”$/, render: (p) => `Moved into “${p[1]}”` },
  { pattern: /^已将“(.*)”移回顶层$/, render: (p) => `Moved “${p[1]}” to the top level` },
  { pattern: /^删除失败：(.*) 或其父组已锁定$/, render: (p) => `Delete failed: ${p[1]} or its parent group is locked` },
  { pattern: /^删除失败：(.*) 被锁定或为唯一图层$/, render: (p) => `Delete failed: ${p[1]} is locked or is the only layer` },
  { pattern: /^已(克隆|修复) (\d+) 个像素，可撤销$/, render: (p, t) => `${t(p[1])}: ${p[2]} pixels. Undo is available.` },
  { pattern: /^正在准备 (.*) 的中性预览…$/, render: (p) => `Preparing a neutral preview of ${p[1]}…` },
  { pattern: /^(\d+) 个合成结果尚未加入项目，可在任务菜单重试$/, render: (p) => `${p[1]} merged results are not in a project yet. Retry from the task menu.` },
  { pattern: /^(\d+) 个项目仍在清理，将在下次启动继续$/, render: (p) => `${p[1]} projects still need cleanup; it will continue at the next launch` },
  { pattern: /^已恢复 (\d+) 个合成结果到当前项目$/, render: (p) => `Restored ${p[1]} merged results to this project` },
  { pattern: /^已加入合成结果：(.+)$/, render: (p, t) => `Merged result added: ${t(p[1])}` },
  { pattern: /^合成结果已在项目中：(.+)$/, render: (p, t) => `Merged result already in project: ${t(p[1])}` },
  { pattern: /^(.+)已完成，结果已作为新图层加入原项目$/, render: (p, t) => `${t(p[1])} complete. The result is a new layer in the original project.` },
  { pattern: /^正在检查 (\d+) 张已接收照片$/, render: (p) => `Checking ${p[1]} received photos` },
  { pattern: /^(.+)已创建，正在本机处理$/, render: (p, t) => `${t(p[1])} created; processing on this device` },
  { pattern: /^已检查 (\d+) 张(.+)，请确认参与项$/, render: (p, t) => `Checked ${p[1]} ${t(p[2])}. Confirm which to include.` },
  { pattern: /^已检查 (\d+) 张(.+)，建议以 (.+) 为参考$/, render: (p, t) => `Checked ${p[1]} ${t(p[2])}. Suggested reference: ${p[3]}` },
  { pattern: /^已(更新|添加)(文字|形状)图层$/, render: (p, t) => `${t(p[2])} layer ${p[1] === '更新' ? 'updated' : 'added'}` },
  { pattern: /^(\d+) 个顶点；至少 3 个后点“完成多边形”$/, render: (p) => `${p[1]} vertices; tap Finish polygon after at least 3` },
  { pattern: /^(橡皮擦|画笔)已修改 (\d+) 个像素(（受活动选区限制）)?$/, render: (p, t) => `${t(p[1])} changed ${p[2]} pixels${p[3] ? ' (limited by active selection)' : ''}` },
  { pattern: /^已读取 (\d+) 个候选；选择会作为新配方持久化，原结果保持不变。$/, render: (p) => `${p[1]} candidates loaded. Choices are saved in a new recipe; the original result is unchanged.` },
  { pattern: /^已读取 (\d+) 帧分析；改选会建立独立新版本。$/, render: (p) => `Analysis for ${p[1]} frames loaded. Changing choices creates a separate version.` },
  { pattern: /^(已完成|已计算并融合|已融合|已映射) (\d+) \/ (\d+) 个 ?(全景 warp 与接缝|景深|HDR|加权曝光融合|轨迹决定感知的星空堆栈) ?条带$/, render: (p) => `Processed ${p[2]} / ${p[3]} image tiles` },
  { pattern: /^已检查 (\d+) \/ (\d+) 组候选重叠$/, render: (p) => `Checked ${p[1]} / ${p[2]} candidate overlaps` },
  { pattern: /^已准备 (\d+) \/ (\d+) 张全分辨率 warp 来源$/, render: (p) => `Prepared ${p[1]} / ${p[2]} full-resolution source images` },
  { pattern: /^(\d+) × (\d+) 全景已按磁盘条带写入$/, render: (p) => `${p[1]} × ${p[2]} panorama saved` },
  { pattern: /^全局求解完成：(\d+) 条约束，剔除 (\d+) 条异常边，缩略图中位残差 ([\d.]+) px$/, render: (p) => `Global alignment complete: ${p[1]} constraints, ${p[2]} outlier edges excluded, thumbnail median residual ${p[3]} px` },
  { pattern: /^已校验 (\d+)\/(\d+) 帧$/, render: (p) => `Checked ${p[1]}/${p[2]} frames` },
  { pattern: /^正在解码 (.*)$/, render: (p) => `Decoding ${p[1]}` },
  { pattern: /^已提交 (\d+)\/(\d+) 帧到 H.264 编码器$/, render: (p) => `Sent ${p[1]}/${p[2]} frames to the H.264 encoder` },
  { pattern: /^已解码校验 (\d+) \/ (\d+) 张(?:全景)?素材$/, render: (p) => `Decoded and checked ${p[1]} / ${p[2]} photos` },
  { pattern: /^已确认 (\d+) \/ (\d+) 张画面不执行自动对齐$/, render: (p) => `Confirmed ${p[1]} / ${p[2]} photos without automatic alignment` },
  { pattern: /^已使用 (.*) 作为持久化参考帧$/, render: (p) => `Using ${p[1]} as the saved reference frame` },
  { pattern: /^已配准 (\d+) \/ (\d+) 张：位移 ([-\d.]+), ([-\d.]+) px，旋转 ([-\d.]+)°，尺度 ([\d.]+)，置信 (\d+)%[，,]重叠 (\d+)%$/, render: (p) => `Aligned ${p[1]} / ${p[2]}: shift ${p[3]}, ${p[4]} px, rotation ${p[5]}°, scale ${p[6]}, confidence ${p[7]}%, overlap ${p[8]}%` },
  { pattern: /^检测到 (\d+) 个星空轨迹候选，已应用逐项决定$/, render: (p) => `${p[1]} star-field trail candidates detected; individual choices applied` },
  { pattern: /^检测到 (\d+) 个可缩减星点$/, render: (p) => `${p[1]} stars detected for reduction` },
  { pattern: /^已局部缩减 (\d+) 个星点$/, render: (p) => `Reduced ${p[1]} stars locally` },
  { pattern: /^已分析 (\d+) \/ (\d+) 张素材的星点与地景结构$/, render: (p) => `Analyzed sky and foreground in ${p[1]} / ${p[2]} photos` },
  { pattern: /^已从参考帧生成可检查的天空边界（天空覆盖 (\d+)%）$/, render: (p) => `Sky boundary generated from the reference frame (${p[1]}% sky coverage)` },
  { pattern: /^已完成 (\d+) \/ (\d+) 个有界内存堆栈条带$/, render: (p) => `Stacked ${p[1]} / ${p[2]} image tiles` },
  { pattern: /^长曝光平滑（约等效 ([\d.]+) 秒）$/, render: (p) => `Long-exposure smoothing (about ${p[1]} seconds equivalent)` },
  { pattern: /^检测到 (\d+) 个运动区域候选，已应用逐项保留\/删除决定$/, render: (p) => `${p[1]} motion candidates detected; individual keep/remove choices applied` },
  { pattern: /^(.+)像素已规范为非预乘 RGBA 输出$/, render: (p, t) => `${t(p[1])} pixels prepared for output` },
  { pattern: /^(.+)结果已按条带写入本地文件$/, render: (p, t) => `${t(p[1])} result saved locally` },
  { pattern: /^已分析 (\d+) \/ (\d+) 帧中央亮度、清晰度与配准置信$/, render: (p) => `Analyzed brightness, sharpness and alignment confidence for ${p[1]} / ${p[2]} frames` },
  { pattern: /^自动检测后仅剩 (\d+) 帧可用；请检查素材，或把坏帧策略改为“保留并记录”后重试$/, render: (p) => `Only ${p[1]} frames remain after checks. Review photos or choose Keep & flag for bad frames and try again.` },
  { pattern: /^已应用 (\d+)% 去闪、(\d+)% 稳定和 (\d+) 个调色关键帧；(\d+) 帧按策略剔除$/, render: (p) => `Applied ${p[1]}% deflicker, ${p[2]}% stabilization and ${p[3]} color keyframes; excluded ${p[4]} frames` },
  { pattern: /^已渲染 (\d+) \/ (\d+) 帧去闪序列$/, render: (p) => `Rendered ${p[1]} / ${p[2]} deflickered frames` },
  { pattern: /^延时 MP4 已完成：(\d+) 帧，(\d+) × (\d+)，(\d+) fps$/, render: (p) => `Timelapse MP4 complete: ${p[1]} frames, ${p[2]} × ${p[3]}, ${p[4]} fps` },
  { pattern: /^(.+)需要 (\d+) 到 (\d+) 张素材$/, render: (p, t) => `${t(p[1])} requires ${p[2]}–${p[3]} photos` },
  { pattern: /^单个素材集最多保存 (\d+) 张素材$/, render: (p) => `A photo group can contain at most ${p[1]} photos` },
  { pattern: /^可解码素材中不存在满足 (\d+) 张要求的合法组合$/, render: (p) => `No valid combination of ${p[1]} decodable photos is available` },
  { pattern: /^(.*) 被重复选择$/, render: (p) => `${p[1]} was selected more than once` },
  { pattern: /^(.*) 的 RAW 相机与色彩证据尚未通过验证，未复制此文件$/, render: (p) => `${p[1]} has unverified RAW camera and color support. The file was not copied.` },
  { pattern: /^(.*) 的文件格式不受此工作流支持$/, render: (p) => `${p[1]} has a format not supported by this workflow` },
  { pattern: /^(\d+) 个本地项目$/, render: (p) => `${p[1]} local projects` },
  { pattern: /^已重命名为“(.*)”$/, render: (p) => `Renamed to “${p[1]}”` },
  { pattern: /^已从项目列表移除“(.*)” · 8 秒内可撤销 · 原始照片未删除$/, render: (p) => `Removed “${p[1]}” from projects · undo within 8 seconds · original photos are kept` },
  { pattern: /^已撤销删除“(.*)” · 项目和原始照片均未更改$/, render: (p) => `Deletion of “${p[1]}” undone · project and original photos unchanged` },
  { pattern: /^项目已删除 · (\d+) 个任务 · (\d+) 组素材 · (\d+) 个输出$/, render: (p) => `Project deleted · ${p[1]} tasks · ${p[2]} photo groups · ${p[3]} outputs` },
  { pattern: /^调整：(.*)$/, render: (p, t) => `Adjust: ${t(p[1])}` },
  { pattern: /^(\d+) 个图层$/, render: (p) => `${p[1]} layers` },
  { pattern: /^投影 · (.+)$/, render: (p, t) => `Projection · ${t(p[1])}` },
  { pattern: /^控制点 (\d+) \/ (\d+)$/, render: (p) => `Control point ${p[1]} / ${p[2]}` },
  { pattern: /^(\d+) 条反馈保存在本机，联网后会自动重发$/, render: (p) => `${p[1]} feedback reports are saved locally and will resend when connected` },
  { pattern: /^暂存 (\d+) 笔 · 尚未写入项目$/, render: (p) => `${p[1]} strokes staged · not yet saved to the project` },
  { pattern: /^来源帧 (\d+) · 置信度 (\d+)% · 范围 (\d+)% × (\d+)%$/, render: (p) => `Source frame ${p[1]} · confidence ${p[2]}% · area ${p[3]}% × ${p[4]}%` },
  { pattern: /^混合模式 · (.+)$/, render: (p, t) => `Blend mode · ${p[1] === '排除' ? 'Exclusion' : t(p[1])}` },
  { pattern: /^阴影裁切 ([\d.]+)%$/, render: (p) => `Shadow clipping ${p[1]}%` },
  { pattern: /^高光裁切 ([\d.]+)%$/, render: (p) => `Highlight clipping ${p[1]}%` },
  { pattern: /^显示预览接近黑场 ([\d.]+)% · 接近白场 ([\d.]+)%$/, render: (p) => `Display preview near black ${p[1]}% · near white ${p[2]}%` },
  { pattern: /^时间、焦距与画面关系连续，(\d+) 张属于同一建议组$/, render: (p) => `Continuous time, focal length and composition: ${p[1]} photos in one suggested group` },
  { pattern: /^发现 (\d+) 组连续素材，建议组 (\d+) 含 (\d+) 张$/, render: (p) => `Found ${p[1]} continuous groups. Suggested group ${p[2]} contains ${p[3]} photos.` },
  { pattern: /^(.*) 暂时无法完成质量分析$/, render: (p) => `Quality analysis unavailable for ${p[1]}` },
  { pattern: /^(.*) 可能存在明显模糊或曝光问题$/, render: (p) => `${p[1]} may have significant blur or exposure issues` },
  { pattern: /^(.*) 有较多高光区域达到白场$/, render: (p) => `${p[1]} has substantial highlight clipping` },
  { pattern: /^(.*) 的平坦区域存在较强高频噪声$/, render: (p) => `${p[1]} has strong high-frequency noise in flat areas` },
  { pattern: /^▲ 高光警告 ([\d.]+)%$/, render: (p) => `▲ Highlight clipping ${p[1]}%` },
  { pattern: /^▼ 阴影警告 ([\d.]+)%$/, render: (p) => `▼ Shadow clipping ${p[1]}%` },
  { pattern: /^取样 · (-?\d+), (-?\d+)$/, render: (p) => `Source · ${p[1]}, ${p[2]}` },
  { pattern: /^(\d+) × (\d+) · 有效精度 (\d+) 位\/通道$/, render: (p) => `${p[1]} × ${p[2]} · effective precision: ${p[3]} bits/channel` },
  { pattern: /^风光结果精调，(收起操作|展开操作)$/, render: (p, t) => `Refine landscape result, ${t(p[1])}` },
  { pattern: /^‹  展开(.+)$/, render: (p, t) => `‹  Open ${t(p[1])}` },
  { pattern: /^展开(调整|局部|图层|裁切)$/, render: (p, t) => `Open ${t(p[1])}` },
  { pattern: /^目标 · (.+)$/, render: (p, t) => `Intent · ${t(p[1])}` },
  { pattern: /^当前选择约等效 ([\d.]+) 秒曝光$/, render: (p) => `Equivalent exposure: about ${p[1]} seconds` },
  { pattern: /^(\d+) 分$/, render: (p) => `Score ${p[1]}` },
  { pattern: /^当前蒙版 · (.+)$/, render: (p, t) => `Current mask · ${t(p[1])}` },
  { pattern: /^素材组 · (\d+) 张$/, render: (p) => `Photo group · ${p[1]} photos` },
  { pattern: /^素材组 · (\d+) \/ (\d+) 张$/, render: (p) => `Photo group · ${p[1]} / ${p[2]} photos` },
  { pattern: /^已选 (\d+) 张 · 原片不变$/, render: (p) => `${p[1]} selected · originals unchanged` },
  { pattern: /^(加权曝光融合|32F 浮点合成) · 去鬼影 (\d+)$/, render: (p, t) => `${t(p[1])} · deghost ${p[2]}` },
  { pattern: /^边缘过渡 (\d+)$/, render: (p) => `Edge transition ${p[1]}` },
  { pattern: /^(自动|透视|柱面|球面|柱面（近似）|球面（近似）) · (自动裁切|保留完整画布) · 地平线 ([-\d.]+)° · (\d+) 个控制点$/, render: (p, t) => `${t(p[1])} · ${t(p[2])} · horizon ${p[3]}° · ${p[4]} control points` },
  { pattern: /^半径 ([\d.]+) · 强度 (\d+)$/, render: (p) => `Radius ${p[1]} · strength ${p[2]}` },
  { pattern: /^(\d+) fps · PNG 序列$/, render: (p) => `${p[1]} fps · PNG sequence` },
  { pattern: /^建议组 (\d+)$/, render: (p) => `Suggested group ${p[1]}` },
  { pattern: /^评分 (\d+) · 清晰度 (\d+) · 噪声 (\d+)% · 剪切 (\d+)%$/, render: (p) => `Score ${p[1]} · sharpness ${p[2]} · noise ${p[3]}% · clipping ${p[4]}%` },
  { pattern: /^((?:建议组 \d+ · )?(?:\d{2}:\d{2}:\d{2} · )?(?:(?:[\d.]+s|1\/\d+s) · )?(?:\d+mm · )?)(评分 \d+ · 清晰度 \d+ · 噪声 \d+% · 剪切 \d+%|质量分析不可用，可手动决定是否参与)(?: · ((?:清晰度偏低|噪声偏高|曝光偏离|存在剪切)(?:、(?:清晰度偏低|噪声偏高|曝光偏离|存在剪切))*))?$/, render: (p, t) => `${p[1].replace(/^建议组 (\d+)/, 'Suggested group $1')}${t(p[2])}${p[3] ? ` · ${t(p[3])}` : ''}` },
  { pattern: /^素材 (\d+)$/, render: (p) => `Photos ${p[1]}` },
  { pattern: /^正在本机识别 · (\d+)%$/, render: (p) => `Analyzing on this device · ${p[1]}%` },
  { pattern: /^当前保留 (\d+) 帧；原任务、原视频\/序列和分析清单不会被覆盖。$/, render: (p) => `Keeping ${p[1]} frames. The original task, video/sequence and analysis manifest are unchanged.` },
  { pattern: /^选择项目 · (\d+)$/, render: (p) => `Select projects · ${p[1]}` },
  { pattern: /^(\d+) 个图层 · (含 RAW|图像项目)$/, render: (p, t) => `${p[1]} layers · ${t(p[2])}` },
  { pattern: /^(\d+) \/ (\d+) 张$/, render: (p) => `${p[1]} / ${p[2]} photos` },
  { pattern: /^(\d+) \/ (\d+) 张参与素材$/, render: (p) => `${p[1]} / ${p[2]} included photos` },
  { pattern: /^(\d+) 张参与素材有提示；(\d+) 张缺少质量分析。请逐张复核后决定是否保留。$/, render: (p) => `${p[1]} included photos have warnings; ${p[2]} have no quality analysis. Review each before choosing to keep it.` },
  { pattern: /^(.+) · 曝光偏差 ([-+\d.]+) EV · 清晰度 (\d+)% · 配准 (\d+)%$/, render: (p, t) => `${t(p[1])} · exposure offset ${p[2]} EV · sharpness ${p[3]}% · alignment ${p[4]}%` },
  { pattern: /^(选素材|自动检查|合成预览|诊断修正|精调导出)，(已完成|当前阶段|后续阶段)$/, render: (p, t) => `${t(p[1])}, ${t(p[2])}` },
  { pattern: /^(等待开始|正在导出|正在暂停|已暂停|正在取消|已取消|部分失败|全部完成|等待处理) · (\d+) 项$/, render: (p, t) => `${t(p[1])} · ${p[2]} items` },
  { pattern: /^(读取图层|计算选区|合成笔触|保存像素|校验结果|保存编辑结果|提交图层|打开图像|解码像素|克隆像素|融合修复|生成结果|写入项目|读取结果与来源帧|计算活动选区|混入来源像素|生成暂存结果|全量校验 PNG|原子写入暂存|检查图像|完成|处理中) · (\d+)%$/, render: (p, t) => `${t(p[1])} · ${p[2]}%` },
  { pattern: /^(JPEG|PNG|TIFF) · (.+)$/, render: (p, t) => `${p[1]} · ${t(p[2])}` },
  { pattern: /^逐项处理(轨迹|星空轨迹|运动区域|移动对象|运动对象)候选$/, render: (p, t) => `Review ${t(p[1])} candidates` },
  { pattern: /^重新分析(轨迹|星空轨迹|运动区域|移动对象|运动对象)候选$/, render: (p, t) => `Reanalyze ${t(p[1])} candidates` },
  { pattern: /^(轨迹|星空轨迹|运动区域|移动对象|运动对象)候选 (\d+)$/, render: (p, t) => `${t(p[1])} candidate ${p[2]}` },
  { pattern: /^已导入：(.*)$/, render: (p) => `Imported: ${p[1]}` },
  { pattern: /^已打开：(.*)$/, render: (p) => `Opened: ${p[1]}` },
  { pattern: /^已保存：(.*)$/, render: (p) => `Saved: ${p[1]}` },
  { pattern: /^已应用预设：(.*)$/, render: (p) => `Preset applied: ${p[1]}` },
  { pattern: /^已应用 LUT：(.*)$/, render: (p) => `LUT applied: ${p[1]}` },
  { pattern: /^导入失败：(.*)$/, render: (p, t) => `Import failed: ${t(p[1])}` },
  { pattern: /^导出失败：(.*)$/, render: (p, t) => `Export failed: ${t(p[1])}` },
  { pattern: /^保存失败：(.*)$/, render: (p, t) => `Save failed: ${t(p[1])}` },
  { pattern: /^(.+)已更新$/, render: (p, t) => `${t(p[1])} updated` },
  { pattern: /^已重置(.+)$/, render: (p, t) => `${t(p[1])} reset` }
];

export function translateLumenDynamic(source: string, lookup: (source: string) => string): string | undefined {
  const separator = source.indexOf('：');
  if (separator > 0) {
    // 用户名称须先截为不透明参数；“天空已更新”等名称不能再被通用状态后缀解释。
    const nameLabel = LUMEN_NAME_PREFIXES[source.slice(0, separator)];
    if (typeof nameLabel === 'string') return `${nameLabel}: ${source.slice(separator + 1)}`;
  }
  for (let index = 0; index < LUMEN_DISPLAY_PATTERNS.length; index += 1) {
    const candidate = LUMEN_DISPLAY_PATTERNS[index];
    const parts = candidate.pattern.exec(source);
    if (parts !== null) return candidate.render(parts, lookup);
  }
  if (separator > 0) {
    const prefix = source.slice(0, separator);
    const detail = source.slice(separator + 1);
    const errorLabel = LUMEN_ERROR_PREFIXES[prefix];
    if (typeof errorLabel === 'string') return `${errorLabel}: ${lookup(detail)}`;
  }
  // 历史记录的多参数摘要仅由既有参数名称组成，不处理包含未知片段的自由文本。
  if (source.includes('、')) {
    const parts = source.split('、');
    const translated = parts.map((part: string) => lookup(part));
    if (translated.every((part: string, index: number) => part !== parts[index])) return translated.join(', ');
  }
  return undefined;
}
