# The default AI provider for the varbase-e2e CI job, sourced after
# the install with $DR, $DEVAL and $_BUILD_DIR set. The same file in every
# varbase_ai_* project: copy it unchanged.
#
# Drupal CMS AI sets up an amazee.ai trial. When amazee.ai cannot be reached,
# refuses the trial key or answers no chat or embeddings request, the AI
# module's Echo test provider takes every
# operation amazee.ai would have, scenarios tagged @live-ai are skipped and the
# rest still run. The amazee.ai key is cleared too: otherwise the AI admin pages
# wait on amazee.ai for its models until the browser gives up.
# Exports AI_PROVIDER (amazeeio or echoai) and defines ai_echo_only, which the job
# runs again after applying recipes, since Drupal CMS AI may set amazee.ai back.

# Proof only: AMAZEE_UNREACHABLE=1 makes api.amazee.ai unreachable.
if [ -n "$AMAZEE_UNREACHABLE" ]; then echo "127.0.0.1 api.amazee.ai" >> /etc/hosts; fi

ai_default() {
  $DEVAL "echo \Drupal::config('ai.settings')->get('default_providers.$1.provider_id');"
}

# Echo for every operation amazee.ai sets up (not moderation: Echo flags
# everything), and no amazee.ai key, so no page asks amazee.ai for models.
# The trial Key entity stays: with it, Drupal CMS AI does not sign up again.
ai_echo_only() {
  $DEVAL '$c = \Drupal::configFactory()->getEditable("ai.settings"); foreach (["chat", "chat_with_tools", "chat_with_structured_response", "chat_with_complex_json", "chat_with_image_vision", "translate_text", "embeddings", "text_to_image"] as $op) { $c->set("default_providers.$op", ["provider_id" => "echoai", "model_id" => "gpt-test"]); } $c->save(); $a = \Drupal::configFactory()->getEditable("ai_provider_amazeeio.settings"); if (!$a->isNew()) { $a->set("api_key", "")->save(); }'
  $DR cache:rebuild
  if [ "$(ai_default chat)" != "echoai" ] || [ -n "$($DEVAL "echo \Drupal::config('ai_provider_amazeeio.settings')->get('api_key');")" ]; then
    echo "Could not set up the Echo test provider."
    return 1
  fi
}

# The trial signup can fail for a moment on amazee.ai's side: three tries.
for try in 1 2 3; do
  $DR recipe "$_BUILD_DIR/recipes/${PROVIDER_RECIPE:-drupal_cms_ai}"
  $DR cache:rebuild
  if [ -n "$(ai_default chat)" ] && [ -n "$(ai_default embeddings)" ]; then break; fi
  if [ "$try" -lt 3 ]; then sleep 30; fi
done

# One short chat and one embeddings request through the default provider.
# amazee.ai can hand out a trial key and then refuse every request (for example
# when the anonymous trial budget is spent): that counts as unavailable too.
ai_answers() {
  $DEVAL '$s = \Drupal::config("ai.settings"); $m = \Drupal::service("ai.provider"); try { $chat = $s->get("default_providers.chat"); $m->createInstance($chat["provider_id"])->chat(new \Drupal\ai\OperationType\Chat\ChatInput([new \Drupal\ai\OperationType\Chat\ChatMessage("user", "Reply with OK.")]), $chat["model_id"], ["varbase_ci"]); $emb = $s->get("default_providers.embeddings"); $m->createInstance($emb["provider_id"])->embeddings(new \Drupal\ai\OperationType\Embeddings\EmbeddingsInput("OK"), $emb["model_id"], ["varbase_ci"]); echo "AI_ANSWERS"; } catch (\Throwable $e) { echo "AI request failed: " . $e->getMessage(); }' 2>&1 | tail -n 5
}

AI_PROVIDER=$(ai_default chat)
if [ -n "$AI_PROVIDER" ] && [ -n "$(ai_default embeddings)" ]; then
  AI_CHECK=$(ai_answers)
  echo "$AI_CHECK"
  case "$AI_CHECK" in
    *AI_ANSWERS*) ;;
    *) AI_PROVIDER="" ;;
  esac
fi
if [ -z "$AI_PROVIDER" ] || [ -z "$(ai_default embeddings)" ]; then
  echo "################################################################"
  echo "# amazee.ai unavailable or refusing requests: running with the Echo test provider"
  echo "# Scenarios tagged @live-ai are skipped."
  echo "################################################################"
  # Echo lives in the AI module's tests folder.
  chmod u+w "$_BUILD_DIR/web/sites/default" "$_BUILD_DIR/web/sites/default/settings.php"
  echo "\$settings['extension_discovery_scan_tests'] = TRUE;" >> "$_BUILD_DIR/web/sites/default/settings.php"
  $DR cache:rebuild
  $DEVAL '\Drupal::service("module_installer")->install(array_merge(...array_map(fn($a) => explode(",", $a), array_slice($argv, 2))));' ai_test
  ai_echo_only || return 1
  AI_PROVIDER=echoai
  export CUCUMBER_TAGS="(${CUCUMBER_TAGS:-not @wip}) and not @live-ai"
fi
export AI_PROVIDER
echo "Default AI provider: $AI_PROVIDER (chat), $(ai_default embeddings) (embeddings)"
