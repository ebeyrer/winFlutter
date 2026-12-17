export type GeneratePrdRequest = {
  title: string;
  description: string;
};

export type GeneratePrdResponse = {
  /**
   * The path committed in the repo.
   */
  path: string;
  /**
   * Link to view the PRD on GitHub.
   */
  url: string;
  /**
   * Commit SHA (or content SHA) from GitHub response.
   */
  sha: string;
};

