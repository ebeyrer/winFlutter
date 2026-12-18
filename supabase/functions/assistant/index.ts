import { handleAssistant } from "./handler.ts";

Deno.serve((req) => handleAssistant(req));
