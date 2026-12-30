const csrf = document.querySelector('meta[name="csrf-token"]').content;
const log = document.getElementById("log");

async function post(path, body) {
  const response = await fetch(path, {
    method: "POST",
    headers: { "Content-Type": "application/json", "X-CSRF-Token": csrf },
    body: JSON.stringify(body || {}),
  });
  return response.json().catch(() => ({ error: `HTTP ${response.status}` }));
}

function add(kind, text) {
  const item = document.createElement("li");
  item.className = kind;
  item.textContent = text;
  log.append(item);
  item.scrollIntoView();
  return item;
}

async function send(message) {
  add("user", message);
  const pending = add("agent", "Thinking…");
  const data = await post("/api/chat", { message });
  pending.remove();
  for (const tool of data.tools || []) add("tool", `${tool.name}: ${tool.status}`);
  if (data.reply) add("agent", data.reply);
  if (data.error) add("error", data.error);
  for (const url of data.consent || []) {
    const item = add("consent", "Connect your account, then retry: ");
    const link = document.createElement("a");
    link.href = url;
    link.target = "_blank";
    link.rel = "noopener noreferrer";
    link.textContent = "Connect";
    const retry = document.createElement("button");
    retry.type = "button";
    retry.textContent = "Retry";
    retry.addEventListener("click", () => {
      retry.disabled = true;
      send(message);
    });
    item.append(link, " ", retry);
  }
}

document.getElementById("form")?.addEventListener("submit", (event) => {
  event.preventDefault();
  const input = document.getElementById("message");
  const message = input.value.trim();
  input.value = "";
  if (message) send(message);
});

document.getElementById("new")?.addEventListener("click", async () => {
  await post("/api/new");
  log.replaceChildren();
});

document.getElementById("logout")?.addEventListener("click", async () => {
  await post("/api/logout");
  location.reload();
});
