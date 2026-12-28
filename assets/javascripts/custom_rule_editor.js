(() => {
  "use strict";
  function init() {
    const editor = document.getElementById("custom-rule-editor");
    if (!editor || editor.dataset.ready) return;
    editor.dataset.ready = "true";
    const form = document.getElementById("custom-rule-form");
    const event = document.getElementById("custom_achievement_rule_event_name");
    const source = document.getElementById("custom_achievement_rule_condition_json");
    const save = document.getElementById("custom-rule-save");
    const status = document.getElementById("custom-rule-editor-status");
    const hint = document.getElementById("custom-rule-event-hint");
    const catalog = JSON.parse(editor.dataset.catalog);
    const labels = JSON.parse(editor.dataset.labels);
    const sealed = editor.dataset.sealed === "true";
    const enabled = document.getElementById("custom_achievement_rule_enabled");
    const maxDepth = 6, maxNodes = 64, maxChildren = 16;
    let sequence = 0, tree;
    const own = (o, k) => Object.prototype.hasOwnProperty.call(o, k);
    const fresh = () => ({always: true});
    const supported = ["always", "all", "any", "not", "compare", "aggregate"];
    const typeOf = node => {
      if (!node || typeof node !== "object" || Array.isArray(node)) return null;
      if (own(node, "field")) return "compare";
      if (own(node, "aggregate")) return "aggregate";
      const keys = Object.keys(node);
      return keys.length === 1 && supported.includes(keys[0]) ? keys[0] : null;
    };
    function inspect(node, depth = 1) {
      if (depth > maxDepth) throw Error();
      const type = typeOf(node);
      if (!type) throw Error();
      if (type === "all" || type === "any") {
        if (!Array.isArray(node[type]) || node[type].length < 1 || node[type].length > maxChildren) throw Error();
        return 1 + node[type].reduce((sum, child) => sum + inspect(child, depth + 1), 0);
      }
      if (type === "not") return 1 + inspect(node.not, depth + 1);
      if (type === "always") {
        if (node.always !== true) throw Error();
        return 1;
      }
      if (Object.keys(node).length !== 3 || !own(node, "op") || !own(node, "value")) throw Error();
      return 1;
    }
    function elem(name, cls, text) {
      const node = document.createElement(name);
      if (cls) node.className = cls;
      if (text !== undefined) node.textContent = text;
      return node;
    }
    function button(text, action, disabled = false) {
      const control = elem("button", "custom-rule-action", text);
      control.type = "button";
      control.disabled = sealed || disabled;
      control.addEventListener("click", action);
      return control;
    }
    function select(items, current, change) {
      const control = elem("select");
      items.forEach(([value, label]) => {
        const option = elem("option", null, label);
        option.value = value;
        control.append(option);
      });
      control.value = current;
      control.disabled = sealed;
      control.addEventListener("change", () => change(control.value));
      return control;
    }
    function field(parent, title, control) {
      const wrap = elem("div", "custom-rule-field");
      const label = elem("label", null, title);
      control.id = "custom-rule-node-" + (++sequence);
      label.htmlFor = control.id;
      wrap.append(label, control);
      parent.append(wrap);
    }
    const eventFields = () => catalog[event.value] || { fields: {}, aggregates: {} };
    function optionsFor(kind) {
      return kind === "aggregate" ? eventFields().aggregates : eventFields().fields;
    }
    const operators = type => type === "number" ? ["eq", "ne", "lt", "lte", "gt", "gte"] : ["eq", "ne"];
    const operatorSymbols = { eq: "=", ne: "≠", lt: "<", lte: "≤", gt: ">", gte: "≥" };
    const defaultValue = type => type === "boolean" ? true : type === "number" ? 0 : "";
    function comparison(kind) {
      const key = Object.keys(optionsFor(kind))[0];
      if (!key) return fresh();
      return { [kind === "aggregate" ? "aggregate" : "field"]: key, op: "eq", value: defaultValue(optionsFor(kind)[key]) };
    }
    function newNode(kind) {
      switch (kind) {
        case "all": case "any": return { [kind]: [fresh(), fresh()] };
        case "not": return { not: fresh() };
        case "compare": case "aggregate": return comparison(kind);
        default: return fresh();
      }
    }
    function sync() {
      let valid = true;
      try { valid = inspect(tree) <= maxNodes; } catch (_) { valid = false; }
      if (valid) {
        const json = JSON.stringify(tree);
        if (new TextEncoder().encode(json).length > 16384) valid = false;
        else if (!sealed) source.value = json;
      }
      save.disabled = !valid && !(sealed && !enabled.checked);
      status.textContent = valid ? "" : labels.invalid;
    }
    function renderNode(node, change, depth) {
      const box = elem("fieldset", "custom-rule-node");
      box.append(elem("legend", null, labels.node));
      const type = typeOf(node);
      const kinds = supported.filter(k => (k !== "aggregate" || Object.keys(optionsFor(k)).length) &&
        (depth < maxDepth || !["all", "any", "not"].includes(k)));
      field(box, labels.node, select(kinds.map(k => [k, labels[k]]), type, kind => {
        change(newNode(kind)); render();
      }));
      if (type === "all" || type === "any") {
        const children = elem("div", "custom-rule-children");
        node[type].forEach((child, index) => {
          const branch = renderNode(child, replacement => { node[type][index] = replacement; }, depth + 1);
          if (!sealed) branch.append(button(labels.remove, () => { node[type].splice(index, 1); render(); }, node[type].length <= 1));
          children.append(branch);
        });
        box.append(children);
        if (!sealed) box.append(button(labels.add, () => { node[type].push(fresh()); render(); },
          node[type].length >= maxChildren || inspect(tree) >= maxNodes));
      } else if (type === "not") {
        box.append(renderNode(node.not, replacement => { node.not = replacement; }, depth + 1));
      } else if (type === "compare" || type === "aggregate") {
        const key = type === "aggregate" ? "aggregate" : "field";
        const choices = optionsFor(type);
        const grid = elem("div", "custom-rule-grid");
        field(grid, labels[key], select(Object.keys(choices).map(k => [k, k]), node[key], value => {
          node[key] = value; node.op = "eq"; node.value = defaultValue(choices[value]); render();
        }));
        const valueType = choices[node[key]];
        const ops = operators(valueType);
        field(grid, labels.operator, select(ops.map(k => [k, operatorSymbols[k]]), node.op, value => { node.op = value; sync(); }));
        let value;
        if (valueType === "boolean") {
          value = select([["true", labels.boolean_true], ["false", labels.boolean_false]], String(node.value),
            v => { node.value = v === "true"; sync(); });
        } else {
          value = elem("input");
          value.type = valueType === "number" ? "number" : "text";
          value.value = node.value === null ? "" : node.value;
          value.disabled = sealed;
          if (valueType === "number") { value.step = "any"; value.required = true; }
          else value.maxLength = 512;
          value.addEventListener("input", () => { node.value = valueType === "number" ? (value.value === "" ? null : Number(value.value)) : value.value; sync(); });
        }
        field(grid, labels.value, value);
        box.append(grid);
      }
      return box;
    }
    function render() {
      editor.replaceChildren();
      hint.textContent = event.value === "attachment.saved" ? labels.attachment_note : "";
      try {
        if (inspect(tree) > maxNodes) throw Error();
        editor.append(renderNode(tree, replacement => { tree = replacement; }, 1));
      } catch (_) {
        editor.append(elem("p", "warning", labels.invalid));
      }
      if (!sealed) editor.append(button(labels.reset, () => { tree = fresh(); render(); }));
      sync();
    }
    try { tree = JSON.parse(source.value); } catch (_) { tree = null; }
    event.addEventListener("change", () => { tree = fresh(); render(); });
    enabled.addEventListener("change", sync);
    form.addEventListener("submit", e => { sync(); if (save.disabled) e.preventDefault(); });
    render();
  }
  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", init);
  else init();
})();
