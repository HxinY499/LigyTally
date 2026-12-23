/// 各工具共用的进度文案字段，直接显示在对话的处理过程里。
const toolDescSchema = {
  'type': 'string',
  'maxLength': 40,
  'description': '用一句简短中文向用户说明当前操作，不写工具名、字段名或内部 id。',
};
