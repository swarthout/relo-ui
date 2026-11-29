---
name: relo-mini-apps
description: Build compact persistent todo/shopping lists and small tools with correct writable state and native collection actions.
---

create_list(title,items_json) returns {listId,title,items:[{id,text,checked}],summary}.
Use it as data.app. For revisions, read_list(list_id); retain the ID and completed
items. The server owns collection mutations. A list works without decorative photos.

Prefer the shared working composition <ui:TaskList bind-list="data.app" />. It
already provides add/check/remove, visible labels, busy/errors and persistence.
For a compact revision separating completed items use
<ui:TaskList bind-list="data.app" bind-groupCompleted="true" />. Author custom
rows only when the user requests interactions that this component doesn't offer.
Trace a real checkbox label with value:true and assertAction:'assistant.list';
the mock result is the COMPLETE updated list record, including summary.

Use one ui:Card: ui:ResponseHeader, short summary, checkbox rows, add field/action,
empty guidance and error text. Each row: ui:Checkbox, visible flex-1 Text, compact
remove button. For item is read-only: bind-value='item.checked', not model.
For completed text use separate if branches with line-through, rather than ternary.

Toggle handler: try call assistant.list with {listId:app.listId,operation:'toggle',
itemId:item.id,checked:event.value} into updated; set app to updated catch failure
set error to failure.message end. Add/remove use the same returned-app assignment.
List mutations persist automatically; an extra save is only needed for additional
local fields. Keep draft and busy/error outside app if they need not survive reopen.
Do not put draft fields in app when replacing app with the server result.

assistant.list arguments: {listId,operation:'add',text};
{listId,operation:'toggle',itemId,checked:true|false};
{listId,operation:'remove',itemId}; {listId,operation:'snapshot'}.
For remove, use bind-label="'Remove ' + item.text" but slot Text='×' or an Icon,
not the long accessibility label as visible text. Add: model='draft' on ui:Input,
button disabled while draft='' or working, busy handler, clear draft after success.

Trace one actual toggle/add with a complete mock list result. Assert assistant.list
and a resulting summary or added item. No unsupported array functions/coercion.
The action result MUST be inside a result envelope, for example:
{"assistant.list":{"result":{"listId":"list-1","title":"Tasks","items":[{"id":"task-1","text":"Pack","checked":true}],"summary":"1 of 1 completed"}}}.
Do not put listId/items directly under assistant.list. Keep the trace on revisions.
Other small tools may use supported arithmetic and app fields with assistant.save.
