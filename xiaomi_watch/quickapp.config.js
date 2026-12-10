'use strict'

// The SDK's beautified development bundle exhausts the current simulator's
// JS runtime before onInit. Compact syntax without mangling or optimizing logic.
// Keep maps external: inline maps would put the large source back into JS.
const { SwcJsMinimizerRspackPlugin } = require('@rspack/core')

module.exports = {
  postHook(config) {
    if (config.mode !== 'development') return
    if (!config.devtool) config.devtool = 'source-map'
    config.optimization.minimizer = [new SwcJsMinimizerRspackPlugin({
      minimizerOptions: {
        module: true, minify: true, mangle: false, compress: { defaults: false },
        format: { comments: false, beautify: false }
      }
    })]
  }
}
