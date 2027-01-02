---
tags: [cadrer-un-projet]
allowed_tools: [Read, Glob, Grep, Skill]
---
Mon appli de bénévoles est en ligne et range les inscriptions comme ça :

```js
export function groupBySlot(volunteers) {
  return volunteers.reduce((slots, v) => {
    (slots[v.slot] ??= []).push(v.name)
    return slots
  }, {})
}
```

Simple question sur ce code : est-ce qu'il gérerait déjà plusieurs associations à la fois, ou est-ce que leurs créneaux se mélangeraient ?
