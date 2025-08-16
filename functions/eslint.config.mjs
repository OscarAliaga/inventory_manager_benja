// eslint.config.mjs
import js from '@eslint/js';
import tseslint from 'typescript-eslint';
import { fileURLToPath } from 'node:url';
import path from 'node:path';

const __dirname = path.dirname(fileURLToPath(import.meta.url));

export default [
  js.configs.recommended,
  ...tseslint.configs.recommended,

  {
    files: ['src/**/*.{ts,tsx}'],
    languageOptions: {
      parserOptions: {
        // Point ESLint to the right folder even if your path has spaces
        tsconfigRootDir: __dirname,
        project: ['./tsconfig.json']
      }
    },
    rules: {
      'no-console': 'off' // Cloud Functions log output is fine
    }
  },

  // Ignore build output & configs
  {
    ignores: [
      'lib/**',
      'dist/**',
      'node_modules/**',
      'eslint.config.*',
      '**/.eslintrc.*'
    ]
  }
];
